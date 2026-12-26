#!/usr/bin/env python3
"""Verify arm64 Mach-O minos deployment targets and Info.plist LSMinimumSystemVersion for Mizar.app."""

from __future__ import annotations

import argparse
import os
import plistlib
import re
import subprocess
import sys

MACHO_MAGICS = {
    b"\xfe\xed\xfa\xce",
    b"\xce\xfa\xed\xfe",
    b"\xfe\xed\xfa\xcf",
    b"\xcf\xfa\xed\xfe",
    b"\xca\xfe\xba\xbe",
    b"\xbe\xba\xfe\xca",
}

SELF_BUILT_RELS = {
    "Contents/MacOS/Mizar",
    "Contents/MacOS/mizar-core",
    "Contents/MacOS/vd_helper",
}


def parse_version(ver: str) -> tuple[int, int, int]:
    parts = [int(p) for p in ver.strip().split(".")]
    while len(parts) < 3:
        parts.append(0)
    return (parts[0], parts[1], parts[2])


def is_macho(path: str) -> bool:
    try:
        with open(path, "rb") as f:
            head = f.read(4)
        return head in MACHO_MAGICS
    except OSError:
        return False


def get_arm64_minos(path: str) -> str:
    archs = subprocess.check_output(["lipo", "-archs", path], text=True).strip().split()
    if "arm64" not in archs:
        raise RuntimeError(f"missing arm64 slice (archs: {' '.join(archs)})")
    out = subprocess.check_output(["otool", "-l", "-arch", "arm64", path], text=True)
    # Prefer LC_BUILD_VERSION (macOS 10.14+ / arm64 standard)
    m = re.search(r"cmd LC_BUILD_VERSION\b.*?minos\s+([0-9]+(?:\.[0-9]+)*)", out, re.S)
    if m:
        return m.group(1)
    # Fallback for older Mach-O load command
    m = re.search(r"cmd LC_VERSION_MIN_MACOSX\b.*?version\s+([0-9]+(?:\.[0-9]+)*)", out, re.S)
    if m:
        return m.group(1)
    raise RuntimeError("no LC_BUILD_VERSION or LC_VERSION_MIN_MACOSX found")


def verify_bundle(stage_app: str, max_minos_str: str, strict_minos: bool) -> int:
    stage_app = os.path.abspath(stage_app)

    # Validate Info.plist version and minimum system version metadata
    plist_path = os.path.join(stage_app, "Contents", "Info.plist")
    if not os.path.isfile(plist_path):
        print(f"error: missing Info.plist at {plist_path}", file=sys.stderr)
        return 1
    with open(plist_path, "rb") as f:
        plist = plistlib.loads(f.read())
    ls_min = plist.get("LSMinimumSystemVersion", "")
    if ls_min != max_minos_str:
        print(f"error: Info.plist LSMinimumSystemVersion ({ls_min!r}) != {max_minos_str!r}", file=sys.stderr)
        return 1

    max_minos = parse_version(max_minos_str)

    macho_files: list[tuple[str, str]] = []
    contents_dir = os.path.join(stage_app, "Contents")
    for root, _, files in os.walk(contents_dir):
        for name in sorted(files):
            full = os.path.join(root, name)
            if os.path.islink(full):
                continue
            if is_macho(full):
                rel = os.path.relpath(full, stage_app)
                macho_files.append((rel, full))

    found_self_built = {rel for rel, _ in macho_files if rel in SELF_BUILT_RELS}
    missing_self_built = sorted(SELF_BUILT_RELS - found_self_built)
    if missing_self_built:
        print(f"error: missing self-built Mach-O binary(ies): {', '.join(missing_self_built)}", file=sys.stderr)
        return 1

    self_errors: list[str] = []
    nested_errors: list[str] = []
    nested_warnings: list[str] = []
    nested_ok = 0

    for rel, full in sorted(macho_files):
        is_self = rel in SELF_BUILT_RELS
        try:
            minos_str = get_arm64_minos(full)
            minos_ver = parse_version(minos_str)
        except Exception as exc:
            if is_self:
                self_errors.append(f"{rel}: {exc}")
            else:
                nested_errors.append(f"{rel}: {exc}")
            continue

        if minos_ver > max_minos:
            msg = f"{rel}: arm64 minos {minos_str} > {max_minos_str}"
            if is_self:
                self_errors.append(msg)
            elif strict_minos:
                nested_errors.append(msg)
            else:
                nested_warnings.append(msg)
        elif not is_self:
            nested_ok += 1

    if self_errors:
        print("error: self-built Mizar binaries exceed macOS deployment target:", file=sys.stderr)
        for err in self_errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    if nested_errors:
        print("error: strict Mach-O minos check failed for nested bundle binary(ies):", file=sys.stderr)
        for err in nested_errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    if nested_warnings:
        print(
            f"[Mizar] warning: {len(nested_warnings)} bundled dylib(s) exceed macOS {max_minos_str} "
            "(expected on newer local macOS hosts using host Homebrew bottles; strict CI/Release runners enforce <= "
            f"{max_minos_str} via --strict-minos):",
            file=sys.stderr,
        )
        for warn in nested_warnings:
            print(f"  - {warn}", file=sys.stderr)

    print(
        f"[Mizar] Verified arm64 Mach-O minos <= {max_minos_str} "
        f"(self-built: {len(found_self_built)}/{len(SELF_BUILT_RELS)} OK; "
        f"nested: {nested_ok} OK, {len(nested_warnings)} host warning(s))."
    )
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Verify Mizar.app arm64 Mach-O minos deployment target.")
    parser.add_argument("--app", required=True, help="Path to Mizar.app bundle")
    parser.add_argument("--max-minos", default="15.0", help="Maximum allowed arm64 minos version (default: 15.0)")
    parser.add_argument("--strict", action="store_true", help="Fail if any nested dylib exceeds --max-minos")
    args = parser.parse_args(argv)
    return verify_bundle(args.app, args.max_minos, args.strict)


if __name__ == "__main__":
    sys.exit(main())
