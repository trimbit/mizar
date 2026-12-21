"""Regression tests for Mizar arm64 Mach-O minos and bundle version gates."""

from __future__ import annotations

import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
VERIFY_MINOS_SCRIPT = REPO_ROOT / "scripts" / "verify_bundle_minos.py"
BUILD_APP_SCRIPT = REPO_ROOT / "scripts" / "build-mizar-app.sh"


def _compile_tiny_macho(out_path: Path, minos: str, dylib: bool = False) -> None:
    out_path.parent.mkdir(parents=True, exist_ok=True)
    src = "int mizar_stub(void) { return 0; }\n" if dylib else "int main(void) { return 0; }\n"
    cmd = ["cc", "-x", "c", "-arch", "arm64", f"-mmacosx-version-min={minos}"]
    if dylib:
        cmd.append("-dynamiclib")
    cmd.extend(["-o", str(out_path), "-"])
    subprocess.run(cmd, input=src, text=True, check=True, capture_output=True)


def _write_info_plist(app_dir: Path, ls_min: str = "15.0", version: str = "0.3.0") -> None:
    plist_path = app_dir / "Contents" / "Info.plist"
    plist_path.parent.mkdir(parents=True, exist_ok=True)
    payload = {
        "CFBundleIdentifier": "io.github.trimbit.mizar",
        "CFBundleShortVersionString": version,
        "CFBundleVersion": version,
        "LSMinimumSystemVersion": ls_min,
    }
    plist_path.write_bytes(plistlib.dumps(payload))


class PackagingGatesRegressionTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls._tmp = tempfile.TemporaryDirectory(prefix="mizar-pkg-gates-")
        cls.tmp_root = Path(cls._tmp.name)
        cls.bin_15 = cls.tmp_root / "bin15"
        cls.bin_newer = cls.tmp_root / "bin151"
        cls.dylib_15 = cls.tmp_root / "libok.dylib"
        cls.dylib_newer = cls.tmp_root / "libnew.dylib"
        _compile_tiny_macho(cls.bin_15, "15.0", dylib=False)
        _compile_tiny_macho(cls.bin_newer, "15.1", dylib=False)
        _compile_tiny_macho(cls.dylib_15, "15.0", dylib=True)
        _compile_tiny_macho(cls.dylib_newer, "15.1", dylib=True)

    @classmethod
    def tearDownClass(cls) -> None:
        cls._tmp.cleanup()

    def _make_bundle(
        self,
        name: str,
        *,
        ls_min: str = "15.0",
        mizar_bin: Path | None = None,
        core_bin: Path | None = None,
        vd_bin: Path | None = None,
        nested_dylib: Path | None = None,
    ) -> Path:
        app = self.tmp_root / f"{name}.app"
        if app.exists():
            shutil.rmtree(app)
        macos_dir = app / "Contents" / "MacOS"
        fw_dir = app / "Contents" / "Frameworks"
        macos_dir.mkdir(parents=True, exist_ok=True)
        fw_dir.mkdir(parents=True, exist_ok=True)
        _write_info_plist(app, ls_min=ls_min)

        for target_name, src in (
            ("Mizar", mizar_bin),
            ("mizar-core", core_bin),
            ("vd_helper", vd_bin),
        ):
            if src is not None:
                shutil.copy2(src, macos_dir / target_name)
        if nested_dylib is not None:
            shutil.copy2(nested_dylib, fw_dir / nested_dylib.name)
        return app

    def _run_verify(self, app: Path, strict: bool = False) -> subprocess.CompletedProcess[str]:
        cmd = [sys.executable, str(VERIFY_MINOS_SCRIPT), "--app", str(app), "--max-minos", "15.0"]
        if strict:
            cmd.append("--strict")
        return subprocess.run(cmd, text=True, capture_output=True)

    def test_compliant_bundle_passes_non_strict_and_strict(self) -> None:
        app = self._make_bundle(
            "compliant",
            mizar_bin=self.bin_15,
            core_bin=self.bin_15,
            vd_bin=self.bin_15,
            nested_dylib=self.dylib_15,
        )
        res_local = self._run_verify(app, strict=False)
        self.assertEqual(res_local.returncode, 0, res_local.stderr)
        self.assertIn("self-built: 3/3 OK", res_local.stdout)

        res_strict = self._run_verify(app, strict=True)
        self.assertEqual(res_strict.returncode, 0, res_strict.stderr)
        self.assertIn("nested: 1 OK, 0 host warning(s)", res_strict.stdout)

    def test_self_built_minos_exceeding_15_fails_even_in_local_mode(self) -> None:
        app = self._make_bundle(
            "bad-self-minos",
            mizar_bin=self.bin_15,
            core_bin=self.bin_newer,
            vd_bin=self.bin_15,
            nested_dylib=self.dylib_15,
        )
        res = self._run_verify(app, strict=False)
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("Contents/MacOS/mizar-core", res.stderr)
        self.assertIn("> 15.0", res.stderr)

    def test_nested_dylib_exceeding_15_warns_locally_and_fails_strict(self) -> None:
        app = self._make_bundle(
            "nested-newer-dylib",
            mizar_bin=self.bin_15,
            core_bin=self.bin_15,
            vd_bin=self.bin_15,
            nested_dylib=self.dylib_newer,
        )
        res_local = self._run_verify(app, strict=False)
        self.assertEqual(res_local.returncode, 0, res_local.stderr)
        self.assertIn("warning: 1 bundled dylib(s) exceed macOS 15.0", res_local.stderr)
        self.assertIn("Contents/Frameworks/libnew.dylib", res_local.stderr)

        res_strict = self._run_verify(app, strict=True)
        self.assertNotEqual(res_strict.returncode, 0)
        self.assertIn("strict Mach-O minos check failed", res_strict.stderr)
        self.assertIn("Contents/Frameworks/libnew.dylib", res_strict.stderr)

    def test_info_plist_ls_minimum_system_version_mismatch_fails(self) -> None:
        app = self._make_bundle(
            "bad-plist-minos",
            ls_min="14.0",
            mizar_bin=self.bin_15,
            core_bin=self.bin_15,
            vd_bin=self.bin_15,
        )
        res = self._run_verify(app, strict=True)
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("LSMinimumSystemVersion", res.stderr)

    def test_missing_self_built_executable_fails(self) -> None:
        app = self._make_bundle(
            "missing-vd-helper",
            mizar_bin=self.bin_15,
            core_bin=self.bin_15,
            vd_bin=None,
        )
        res = self._run_verify(app, strict=False)
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("Contents/MacOS/vd_helper", res.stderr)

    def test_build_mizar_app_rejects_invalid_version_and_non_numeric_build_version(self) -> None:
        bad_ver = subprocess.run(
            ["bash", str(BUILD_APP_SCRIPT), "--version", "v0.3.0-abc123"],
            text=True,
            capture_output=True,
        )
        self.assertNotEqual(bad_ver.returncode, 0)
        self.assertIn("MAJOR.MINOR.PATCH", bad_ver.stderr)

        bad_build = subprocess.run(
            ["bash", str(BUILD_APP_SCRIPT), "--version", "0.3.0", "--build-version", "0.3.0-abc123"],
            text=True,
            capture_output=True,
        )
        self.assertNotEqual(bad_build.returncode, 0)
        self.assertIn("CFBundleVersion must be numeric dotted", bad_build.stderr)


if __name__ == "__main__":
    unittest.main()
