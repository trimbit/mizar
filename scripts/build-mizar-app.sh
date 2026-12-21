#!/bin/bash
set -euo pipefail

# Build-only bundler for Mizar.app inside the local checkout's build/ directory.
# Never modifies /Applications, ~/Library/Application Support/Mizar, or running services.

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${MIZAR_BUILD_DIR:-$REPO_DIR/build}"
APP_OUT="$BUILD_DIR/Mizar.app"
MIZAR_PKG="$REPO_DIR/macos/MizarApp"
BUNDLE_ID="${MIZAR_BUNDLE_ID:-io.github.trimbit.mizar}"
DEFAULT_VERSION="$(tr -d '[:space:]' < "$REPO_DIR/VERSION.txt")"
APP_VERSION="${MIZAR_APP_VERSION:-$DEFAULT_VERSION}"
BUILD_VERSION="${MIZAR_BUILD_VERSION:-}"
RELEASE_CHANNEL="${MIZAR_RELEASE_CHANNEL:-}"
GIT_COMMIT="${MIZAR_GIT_COMMIT:-}"
MIN_MACOS_VERSION="${MIZAR_MIN_MACOS_VERSION:-15.0}"
STRICT_MINOS=false
if [ "${MIZAR_STRICT_MINOS:-0}" = "1" ] || [ "${CI:-false}" = "true" ] || [ "${CI:-0}" = "1" ]; then
    STRICT_MINOS=true
fi
SIGN_IDENTITY="${MIZAR_SIGNING_IDENTITY:-}"
SIGN_IDENTITY_EXPLICIT=false
if [ -n "$SIGN_IDENTITY" ]; then
    SIGN_IDENTITY_EXPLICIT=true
fi
SKIP_CORE=false
NO_WEB=false

usage() {
    cat <<'EOF'
Usage: ./scripts/build-mizar-app.sh [options]

Builds the native SwiftUI/WKWebView Mizar.app server shell wrapping mizar-core
and vd_helper strictly into build/Mizar.app with bundled non-system dylibs.

Options:
  --skip-core             Reuse existing build/mizar-core and build/vd_helper
  --no-web                Build C++ core without rebuilding the Web UI
  --bundle-id <id>        Override CFBundleIdentifier (default: io.github.trimbit.mizar)
  --version <X.Y.Z>       Override CFBundleShortVersionString (strict MAJOR.MINOR.PATCH; default: VERSION.txt)
  --build-version <ver>   Override CFBundleVersion (strict numeric dotted version; default: --version)
  --channel <name>        Optional release channel metadata (release|prerelease|dev|ci|nightly)
  --git-commit <sha>      Optional git commit SHA metadata (7-40 hex chars)
  --strict-minos          Fail if ANY nested Mach-O (including bundled dylibs) exceeds macOS 15.0
                          (auto-enabled when CI=true or MIZAR_STRICT_MINOS=1)
  --sign-identity <id>    Codesign identity (default: auto "Mizar Local Development" -> "-")
  -h, --help              Show this help message
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --skip-core) SKIP_CORE=true ;;
        --no-web) NO_WEB=true ;;
        --bundle-id)
            [ "$#" -ge 2 ] || { echo "error: --bundle-id requires a value" >&2; exit 1; }
            shift; BUNDLE_ID="$1" ;;
        --version)
            [ "$#" -ge 2 ] || { echo "error: --version requires a value" >&2; exit 1; }
            shift; APP_VERSION="$1" ;;
        --build-version)
            [ "$#" -ge 2 ] || { echo "error: --build-version requires a value" >&2; exit 1; }
            shift; BUILD_VERSION="$1" ;;
        --channel)
            [ "$#" -ge 2 ] || { echo "error: --channel requires a value" >&2; exit 1; }
            shift; RELEASE_CHANNEL="$1" ;;
        --git-commit)
            [ "$#" -ge 2 ] || { echo "error: --git-commit requires a value" >&2; exit 1; }
            shift; GIT_COMMIT="$1" ;;
        --strict-minos) STRICT_MINOS=true ;;
        --sign-identity)
            [ "$#" -ge 2 ] || { echo "error: --sign-identity requires a value" >&2; exit 1; }
            shift; SIGN_IDENTITY="$1"; SIGN_IDENTITY_EXPLICIT=true ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; echo "error: unknown option: $1" >&2; exit 1 ;;
    esac
    shift
done

if [ -z "$BUILD_VERSION" ]; then
    BUILD_VERSION="$APP_VERSION"
fi

if ! [[ "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "error: invalid --version '$APP_VERSION': CFBundleShortVersionString must be MAJOR.MINOR.PATCH (e.g. 0.3.0)" >&2
    exit 1
fi
if ! [[ "$BUILD_VERSION" =~ ^[0-9]+(\.[0-9]+){0,3}$ ]]; then
    echo "error: invalid --build-version '$BUILD_VERSION': CFBundleVersion must be numeric dotted integers (e.g. 0.3.0 or 0.3.0.42)" >&2
    exit 1
fi
if [ -n "$RELEASE_CHANNEL" ] && ! [[ "$RELEASE_CHANNEL" =~ ^(release|prerelease|dev|ci|nightly)$ ]]; then
    echo "error: invalid --channel '$RELEASE_CHANNEL': expected one of release|prerelease|dev|ci|nightly" >&2
    exit 1
fi
if [ -n "$GIT_COMMIT" ] && ! [[ "$GIT_COMMIT" =~ ^[0-9a-fA-F]{7,40}$ ]]; then
    echo "error: invalid --git-commit '$GIT_COMMIT': expected 7-40 hex characters" >&2
    exit 1
fi
if ! [[ "$MIN_MACOS_VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
    echo "error: invalid MIZAR_MIN_MACOS_VERSION '$MIN_MACOS_VERSION'" >&2
    exit 1
fi

if [ "$SKIP_CORE" = false ]; then
    CORE_ARGS=()
    if [ "$NO_WEB" = true ]; then
        CORE_ARGS+=(--no-web)
    fi
    MIZAR_BUILD_DIR="$BUILD_DIR" "$REPO_DIR/scripts/build.sh" ${CORE_ARGS[@]+"${CORE_ARGS[@]}"}
fi

[ -x "$BUILD_DIR/mizar-core" ] || { echo "error: missing $BUILD_DIR/mizar-core" >&2; exit 1; }
[ -x "$BUILD_DIR/vd_helper" ] || { echo "error: missing $BUILD_DIR/vd_helper" >&2; exit 1; }

echo "[Mizar] Building SwiftUI/WKWebView host shell (release)..."
SWIFT_SCRATCH_DIR="$BUILD_DIR/.swift-build"
swift build -c release --package-path "$MIZAR_PKG" --scratch-path "$SWIFT_SCRATCH_DIR"
MIZAR_BIN_DIR="$(swift build -c release --package-path "$MIZAR_PKG" --scratch-path "$SWIFT_SCRATCH_DIR" --show-bin-path)"
MIZAR_BIN="$MIZAR_BIN_DIR/Mizar"
[ -x "$MIZAR_BIN" ] || { echo "error: missing built Swift binary at $MIZAR_BIN" >&2; exit 1; }

TMP_ICON_DIR="$(mktemp -d "${TMPDIR:-/tmp}/mizar-icon.XXXXXX")"
trap 'rm -rf "$TMP_ICON_DIR"' EXIT
ICONSET_DIR="$TMP_ICON_DIR/Mizar.iconset"
ICNS_PATH="$TMP_ICON_DIR/Mizar.icns"
swift "$MIZAR_PKG/Resources/generate_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$ICNS_PATH"

STAGE_APP="$BUILD_DIR/.Mizar.app.stage"
rm -rf "$STAGE_APP"
mkdir -p "$STAGE_APP/Contents/MacOS" "$STAGE_APP/Contents/Resources" "$STAGE_APP/Contents/Frameworks"

cp -f "$MIZAR_PKG/Resources/Info.plist" "$STAGE_APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$STAGE_APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$APP_VERSION" "$STAGE_APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$BUILD_VERSION" "$STAGE_APP/Contents/Info.plist"
plutil -replace LSMinimumSystemVersion -string "$MIN_MACOS_VERSION" "$STAGE_APP/Contents/Info.plist"
if [ -n "$RELEASE_CHANNEL" ]; then
    plutil -replace MizarReleaseChannel -string "$RELEASE_CHANNEL" "$STAGE_APP/Contents/Info.plist"
fi
if [ -n "$GIT_COMMIT" ]; then
    plutil -replace MizarGitCommit -string "$GIT_COMMIT" "$STAGE_APP/Contents/Info.plist"
fi
plutil -lint "$STAGE_APP/Contents/Info.plist" >/dev/null

cp -f "$ICNS_PATH" "$STAGE_APP/Contents/Resources/Mizar.icns"
cp -f "$MIZAR_BIN" "$STAGE_APP/Contents/MacOS/Mizar"
cp -f "$BUILD_DIR/mizar-core" "$STAGE_APP/Contents/MacOS/mizar-core"
cp -f "$BUILD_DIR/vd_helper" "$STAGE_APP/Contents/MacOS/vd_helper"
chmod 755 "$STAGE_APP/Contents/MacOS/Mizar" "$STAGE_APP/Contents/MacOS/mizar-core" "$STAGE_APP/Contents/MacOS/vd_helper"

if [ -d "$BUILD_DIR/assets" ]; then
    mkdir -p "$STAGE_APP/Contents/Resources/assets"
    cp -Rf "$BUILD_DIR/assets/." "$STAGE_APP/Contents/Resources/assets/"
fi

echo "[Mizar] Bundling and relocating non-system dylibs..."
python3 - "$STAGE_APP" <<'PY'
import os
import re
import shutil
import stat
import subprocess
import sys

stage_app = os.path.abspath(sys.argv[1])
macos_dir = os.path.join(stage_app, "Contents", "MacOS")
frameworks_dir = os.path.join(stage_app, "Contents", "Frameworks")
executables = [
    os.path.join(macos_dir, "mizar-core"),
    os.path.join(macos_dir, "vd_helper"),
]
all_executables = [os.path.join(macos_dir, "Mizar")] + executables

def run(cmd):
    subprocess.run(cmd, check=True)

def get_deps(macho_path):
    out = subprocess.check_output(["otool", "-L", macho_path], text=True)
    lines = out.splitlines()[1:]
    deps = []
    for line in lines:
        stripped = line.strip()
        if not stripped:
            continue
        dep = stripped.split(" (", 1)[0]
        deps.append(dep)
    return deps

def get_rpaths(macho_path):
    out = subprocess.check_output(["otool", "-l", macho_path], text=True)
    return re.findall(r"cmd LC_RPATH\n\s+cmdsize \d+\n\s+path (.*?) \(offset", out)

def get_install_id(macho_path):
    out = subprocess.check_output(["otool", "-D", macho_path], text=True).splitlines()
    if len(out) >= 2:
        return out[1].strip()
    return None

def is_system_dep(dep):
    return dep.startswith("/System/") or dep.startswith("/usr/lib/")

def is_bundle_rel_rpath(rpath):
    return rpath.startswith("@executable_path") or rpath.startswith("@loader_path")

def resolve_dep(dep, source_path, fallback_rpaths):
    if dep.startswith("/"):
        return dep
    if dep.startswith("@loader_path/"):
        rel = dep[len("@loader_path/"):]
        return os.path.normpath(os.path.join(os.path.dirname(source_path), rel))
    if dep.startswith("@executable_path/"):
        rel = dep[len("@executable_path/"):]
        return os.path.normpath(os.path.join(macos_dir, rel))
    if dep.startswith("@rpath/"):
        rel = dep[len("@rpath/"):]
        search_paths = get_rpaths(source_path) + fallback_rpaths
        for rp in search_paths:
            if rp.startswith("@"):
                continue
            cand = os.path.normpath(os.path.join(rp, rel))
            if os.path.exists(cand):
                return cand
    raise RuntimeError(f"Unable to resolve dependency '{dep}' referenced by '{source_path}'")

# Track bundled libraries by basename and enforce unique realpath per basename
bundled_real_by_name = {}
bundled_src_by_name = {}
bundled_dst_by_name = {}
rewrite_map_for_bin = {}

fallback_rpaths = []
for exe in executables:
    fallback_rpaths.extend([rp for rp in get_rpaths(exe) if not rp.startswith("@")])

queue = []
for exe in executables:
    exe_id = get_install_id(exe)
    exe_changes = []
    for dep in get_deps(exe):
        if is_system_dep(dep) or dep == exe_id:
            continue
        resolved = resolve_dep(dep, exe, fallback_rpaths)
        if not os.path.exists(resolved):
            raise RuntimeError(f"Missing dependency '{resolved}' (from '{dep}') for '{exe}'")
        real = os.path.realpath(resolved)
        base = os.path.basename(dep)
        if base in bundled_real_by_name and bundled_real_by_name[base] != real:
            raise RuntimeError(f"Basename collision for '{base}': {bundled_real_by_name[base]} vs {real}")
        if base not in bundled_real_by_name:
            dst = os.path.join(frameworks_dir, base)
            shutil.copy2(real, dst)
            mode = os.stat(dst).st_mode
            os.chmod(dst, mode | stat.S_IWUSR | stat.S_IRUSR | stat.S_IXUSR | stat.S_IRGRP | stat.S_IXGRP | stat.S_IROTH | stat.S_IXOTH)
            bundled_real_by_name[base] = real
            bundled_src_by_name[base] = resolved
            bundled_dst_by_name[base] = dst
            queue.append(base)
        exe_changes.append((dep, f"@rpath/{base}"))
    rewrite_map_for_bin[exe] = exe_changes

rewrite_map_for_dylib = {}
while queue:
    base = queue.pop(0)
    src = bundled_src_by_name[base]
    dst = bundled_dst_by_name[base]
    own_id = get_install_id(dst)
    changes = []
    for dep in get_deps(dst):
        if is_system_dep(dep) or dep == own_id:
            continue
        resolved = resolve_dep(dep, src, fallback_rpaths)
        if not os.path.exists(resolved):
            raise RuntimeError(f"Missing transitive dependency '{resolved}' (from '{dep}') for '{base}'")
        real = os.path.realpath(resolved)
        dep_base = os.path.basename(dep)
        if dep_base in bundled_real_by_name and bundled_real_by_name[dep_base] != real:
            raise RuntimeError(f"Basename collision for '{dep_base}': {bundled_real_by_name[dep_base]} vs {real}")
        if dep_base not in bundled_real_by_name:
            dep_dst = os.path.join(frameworks_dir, dep_base)
            shutil.copy2(real, dep_dst)
            mode = os.stat(dep_dst).st_mode
            os.chmod(dep_dst, mode | stat.S_IWUSR | stat.S_IRUSR | stat.S_IXUSR | stat.S_IRGRP | stat.S_IXGRP | stat.S_IROTH | stat.S_IXOTH)
            bundled_real_by_name[dep_base] = real
            bundled_src_by_name[dep_base] = resolved
            bundled_dst_by_name[dep_base] = dep_dst
            queue.append(dep_base)
        changes.append((dep, f"@loader_path/{dep_base}"))
    rewrite_map_for_dylib[base] = changes

# Rewrite bundled dylibs
for base, dst in sorted(bundled_dst_by_name.items()):
    args = ["install_name_tool", "-id", f"@rpath/{base}"]
    for old_ref, new_ref in rewrite_map_for_dylib.get(base, []):
        args.extend(["-change", old_ref, new_ref])
    for rp in get_rpaths(dst):
        if not is_bundle_rel_rpath(rp):
            args.extend(["-delete_rpath", rp])
    args.append(dst)
    run(args)

# Rewrite executables
target_rpath = "@executable_path/../Frameworks"
for exe in executables:
    args = ["install_name_tool"]
    changes = rewrite_map_for_bin.get(exe, [])
    for old_ref, new_ref in changes:
        args.extend(["-change", old_ref, new_ref])
    rpaths = get_rpaths(exe)
    for rp in rpaths:
        if not is_bundle_rel_rpath(rp):
            args.extend(["-delete_rpath", rp])
    if changes and target_rpath not in rpaths:
        args.extend(["-add_rpath", target_rpath])
    if len(args) > 1:
        args.append(exe)
        run(args)

def is_allowed_host_rpath(rpath):
    return (
        is_bundle_rel_rpath(rpath)
        or rpath == "/usr/lib/swift"
        or (rpath.startswith("/Applications/Xcode.app/") and "/usr/lib/swift" in rpath)
    )

# Verify zero non-system absolute paths or dangling bundle refs remain
checked_files = list(all_executables) + sorted(bundled_dst_by_name.values())
errors = []
host_binary = os.path.join(macos_dir, "Mizar")
for path in checked_files:
    own_id = get_install_id(path)
    for rp in get_rpaths(path):
        if path == host_binary:
            if not is_allowed_host_rpath(rp):
                errors.append(f"{path}: unexpected LC_RPATH remains: {rp}")
        elif not is_bundle_rel_rpath(rp):
            errors.append(f"{path}: non-bundle LC_RPATH remains: {rp}")
    for dep in get_deps(path):
        if is_system_dep(dep) or dep == own_id:
            continue
        if dep.startswith("@rpath/"):
            target = os.path.join(frameworks_dir, dep[len("@rpath/"):])
            if not os.path.exists(target):
                errors.append(f"{path}: unresolved {dep} -> {target}")
        elif dep.startswith("@loader_path/"):
            target = os.path.normpath(os.path.join(os.path.dirname(path), dep[len("@loader_path/"):]))
            if not os.path.exists(target):
                errors.append(f"{path}: unresolved {dep} -> {target}")
        else:
            errors.append(f"{path}: non-system dependency remains: {dep}")

if errors:
    for err in errors:
        print(f"error: {err}", file=sys.stderr)
    sys.exit(1)

print(f"[Mizar] Bundled {len(bundled_dst_by_name)} dylib(s) into Contents/Frameworks (verified clean).")
PY

# Verify required bundle artifacts before signing
for required in \
    "$STAGE_APP/Contents/Info.plist" \
    "$STAGE_APP/Contents/Resources/Mizar.icns" \
    "$STAGE_APP/Contents/Resources/assets/apps.json" \
    "$STAGE_APP/Contents/Resources/assets/desktop.png" \
    "$STAGE_APP/Contents/Resources/assets/box.png" \
    "$STAGE_APP/Contents/Resources/assets/web/index.html" \
    "$STAGE_APP/Contents/Resources/assets/web/play.html"; do
    if [ ! -f "$required" ]; then
        echo "error: missing required bundle asset: $required" >&2
        exit 1
    fi
done
plutil -lint "$STAGE_APP/Contents/Info.plist" >/dev/null

echo "[Mizar] Verifying arm64 Mach-O minos <= $MIN_MACOS_VERSION (strict=$STRICT_MINOS)..."
python3 - "$STAGE_APP" "$MIN_MACOS_VERSION" "$STRICT_MINOS" <<'PY'
import os
import plistlib
import re
import subprocess
import sys

stage_app = os.path.abspath(sys.argv[1])
max_minos_str = sys.argv[2]
strict_minos = sys.argv[3].lower() == "true"

MACHO_MAGICS = {
    b"\xfe\xed\xfa\xce",
    b"\xce\xfa\xed\xfe",
    b"\xfe\xed\xfa\xcf",
    b"\xcf\xfa\xed\xfe",
    b"\xca\xfe\xba\xbe",
    b"\xbe\xba\xfe\xca",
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


# Validate Info.plist version and minimum system version metadata
plist_path = os.path.join(stage_app, "Contents", "Info.plist")
plist = plistlib.loads(open(plist_path, "rb").read())
ls_min = plist.get("LSMinimumSystemVersion", "")
if ls_min != max_minos_str:
    print(f"error: Info.plist LSMinimumSystemVersion ({ls_min!r}) != {max_minos_str!r}", file=sys.stderr)
    sys.exit(1)

max_minos = parse_version(max_minos_str)
self_built_rels = {
    "Contents/MacOS/Mizar",
    "Contents/MacOS/mizar-core",
    "Contents/MacOS/vd_helper",
}

macho_files = []
for root, _, files in os.walk(os.path.join(stage_app, "Contents")):
    for name in sorted(files):
        full = os.path.join(root, name)
        if os.path.islink(full):
            continue
        if is_macho(full):
            rel = os.path.relpath(full, stage_app)
            macho_files.append((rel, full))

found_self_built = {rel for rel, _ in macho_files if rel in self_built_rels}
missing_self_built = sorted(self_built_rels - found_self_built)
if missing_self_built:
    print(f"error: missing self-built Mach-O binary(ies): {', '.join(missing_self_built)}", file=sys.stderr)
    sys.exit(1)

self_errors = []
nested_errors = []
nested_warnings = []
nested_ok = 0

for rel, full in sorted(macho_files):
    is_self = rel in self_built_rels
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
    sys.exit(1)

if nested_errors:
    print("error: strict Mach-O minos check failed for nested bundle binary(ies):", file=sys.stderr)
    for err in nested_errors:
        print(f"  - {err}", file=sys.stderr)
    sys.exit(1)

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
    f"(self-built: {len(found_self_built)}/{len(self_built_rels)} OK; "
    f"nested: {nested_ok} OK, {len(nested_warnings)} host warning(s))."
)
PY

# Resolve persistent local codesign identity for TCC stability across upgrades
if [ "$SIGN_IDENTITY_EXPLICIT" = false ]; then
    VALID_IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
    ALL_IDENTITIES="$(security find-identity -p codesigning 2>/dev/null || true)"
    if [[ "$VALID_IDENTITIES" == *'"Mizar Local Development"'* ]]; then
        SIGN_IDENTITY="Mizar Local Development"
    elif [[ "$ALL_IDENTITIES" == *'"Mizar Local Development"'* ]]; then
        SIGN_IDENTITY="Mizar Local Development"
        echo "[Mizar] note: using 'Mizar Local Development' (not yet marked trusted in Trust Settings)" >&2
    else
        SIGN_IDENTITY="-"
        echo "[Mizar] warning: no persistent local codesign certificate found; falling back to ad-hoc '-' (TCC permissions will reset on rebuild)" >&2
    fi
fi

# Sign inside-out for single-bundle TCC inheritance
SIGN_ARGS=(--force --sign "$SIGN_IDENTITY")
if [ "$SIGN_IDENTITY" = "-" ] || [[ "$SIGN_IDENTITY" == *"Local Development"* ]]; then
    SIGN_ARGS+=(--timestamp=none)
fi
echo "[Mizar] Signing bundle with identity: $SIGN_IDENTITY"

shopt -s nullglob
for dylib in "$STAGE_APP/Contents/Frameworks/"*.dylib; do
    codesign "${SIGN_ARGS[@]}" "$dylib"
done
shopt -u nullglob

codesign "${SIGN_ARGS[@]}" "$STAGE_APP/Contents/MacOS/vd_helper"
codesign "${SIGN_ARGS[@]}" "$STAGE_APP/Contents/MacOS/mizar-core"
codesign "${SIGN_ARGS[@]}" "$STAGE_APP/Contents/MacOS/Mizar"
codesign "${SIGN_ARGS[@]}" "$STAGE_APP"
codesign --verify --deep --strict "$STAGE_APP"

rm -rf "$APP_OUT"
mv "$STAGE_APP" "$APP_OUT"
echo "[Mizar] Built app bundle: $APP_OUT (Bundle ID: $BUNDLE_ID, version: $APP_VERSION, build: $BUILD_VERSION${RELEASE_CHANNEL:+, channel: $RELEASE_CHANNEL})"
