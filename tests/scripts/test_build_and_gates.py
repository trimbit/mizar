"""Regression tests for build-time git metadata, FFmpeg cache isolation, and shared gates."""

from __future__ import annotations

import hashlib
import io
import os
import re
import subprocess
import tarfile
import tempfile
import time
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
GEN_VERSION_SCRIPT = REPO_ROOT / "cmake" / "prep" / "generate_build_version.cmake"
FFMPEG_CMAKE = REPO_ROOT / "cmake" / "dependencies" / "ffmpeg.cmake"


def _git(repo: Path, *args: str) -> str:
    res = subprocess.run(
        ["git", *args],
        cwd=repo,
        text=True,
        capture_output=True,
        check=True,
    )
    return res.stdout.strip()


def _parse_version_header(header: Path) -> tuple[str, str]:
    text = header.read_text()
    ver = re.search(r'#define PROJECT_VERSION "([^"]*)"', text)
    commit = re.search(r'#define PROJECT_VERSION_COMMIT "([^"]*)"', text)
    assert ver is not None and commit is not None, f"Unexpected header:\n{text}"
    return ver.group(1), commit.group(1)


def _make_fake_ffmpeg_tarball(dest: Path, marker: bytes) -> str:
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tarfile.open(dest, "w:gz") as tf:
        for rel, payload in (
            ("ffmpeg/lib/libavcodec.a", marker),
            ("ffmpeg/lib/libswscale.a", b"swscale"),
            ("ffmpeg/lib/libavutil.a", b"avutil"),
            ("ffmpeg/lib/libcbs.a", b"cbs"),
            ("ffmpeg/lib/libSvtAv1Enc.a", b"svtav1"),
            ("ffmpeg/lib/libx264.a", b"x264"),
            ("ffmpeg/lib/libx265.a", b"x265"),
            ("ffmpeg/include/libavcodec/avcodec.h", b"/* stub */\n"),
        ):
            info = tarfile.TarInfo(name=rel)
            info.size = len(payload)
            tf.addfile(info, io.BytesIO(payload))
    return hashlib.sha256(dest.read_bytes()).hexdigest()


class BuildVersionMetadataTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="mizar-ver-test-")
        self.root = Path(self._tmp.name)
        self.repo = self.root / "repo"
        self.repo.mkdir()
        self.header = self.root / "out" / "mizar_build_version.h"

        _git(self.repo, "init", "-b", "feature/test")
        _git(self.repo, "config", "user.name", "Mizar Test")
        _git(self.repo, "config", "user.email", "test@mizar.invalid")
        (self.repo / "VERSION.txt").write_text("0.3.0\n")
        (self.repo / "tracked.txt").write_text("v1\n")
        _git(self.repo, "add", "VERSION.txt", "tracked.txt")
        _git(self.repo, "commit", "-m", "init")
        self.commit1 = _git(self.repo, "rev-parse", "--short", "HEAD")

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _run_gen(self, env_extra: dict[str, str] | None = None) -> None:
        env = {k: v for k, v in os.environ.items() if k not in ("BRANCH", "BUILD_VERSION", "COMMIT")}
        if env_extra:
            env.update(env_extra)
        subprocess.run(
            [
                "cmake",
                f"-DSOURCE_DIR={self.repo}",
                f"-DOUTPUT_FILE={self.header}",
                "-DBASE_VERSION=0.3.0",
                "-P",
                str(GEN_VERSION_SCRIPT),
            ],
            env=env,
            check=True,
            capture_output=True,
            text=True,
        )

    def test_branch_commit_dirty_and_noop_mtime(self) -> None:
        self._run_gen()
        self.assertEqual(_parse_version_header(self.header), (f"0.3.0-{self.commit1}", self.commit1))

        # No-op regeneration must preserve mtime so Ninja skips recompiling consumers.
        mtime1 = self.header.stat().st_mtime_ns
        time.sleep(0.02)
        self._run_gen()
        self.assertEqual(self.header.stat().st_mtime_ns, mtime1)

        # Dirty working tree appends -dirty, restoring clean removes it.
        (self.repo / "tracked.txt").write_text("dirty\n")
        self._run_gen()
        self.assertEqual(_parse_version_header(self.header), (f"0.3.0-{self.commit1}-dirty", self.commit1))
        (self.repo / "tracked.txt").write_text("v1\n")
        self._run_gen()
        self.assertEqual(_parse_version_header(self.header), (f"0.3.0-{self.commit1}", self.commit1))

        # Advancing HEAD updates both version suffix and commit.
        (self.repo / "tracked.txt").write_text("v2\n")
        _git(self.repo, "add", "tracked.txt")
        _git(self.repo, "commit", "-m", "second")
        commit2 = _git(self.repo, "rev-parse", "--short", "HEAD")
        self.assertNotEqual(commit2, self.commit1)
        self._run_gen()
        self.assertEqual(_parse_version_header(self.header), (f"0.3.0-{commit2}", commit2))

        # Main branch omits commit suffix in PROJECT_VERSION while preserving PROJECT_VERSION_COMMIT.
        _git(self.repo, "branch", "-m", "main")
        self._run_gen()
        self.assertEqual(_parse_version_header(self.header), ("0.3.0", commit2))

        # Explicit CI overrides take precedence.
        self._run_gen({"BRANCH": "release", "BUILD_VERSION": "v0.9.1", "COMMIT": "abc1234"})
        self.assertEqual(_parse_version_header(self.header), ("0.9.1", "abc1234"))


class FfmpegCacheIsolationTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="mizar-ffmpeg-cache-")
        self.root = Path(self._tmp.name)
        self.build_dir = self.root / "build"
        self.build_dir.mkdir()
        self.ffmpeg_text = FFMPEG_CMAKE.read_text()

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _make_patched_script(self, tag: str, sha256: str, url_base: str) -> Path:
        patched = self.ffmpeg_text
        patched = re.sub(
            r'set\(FFMPEG_RELEASE_TAG "[^"]+"\)',
            f'set(FFMPEG_RELEASE_TAG "{tag}")',
            patched,
            count=1,
        )
        patched = re.sub(
            r'set\(FFMPEG_RELEASE_URL "[^"]+"\)',
            f'set(FFMPEG_RELEASE_URL "{url_base}")',
            patched,
            count=1,
        )
        patched = re.sub(
            r'set\(FFMPEG_EXPECTED_SHA256 "[0-9a-f]{64}"\)',
            f'set(FFMPEG_EXPECTED_SHA256 "{sha256}")',
            patched,
            count=1,
        )
        script = self.root / f"ffmpeg_{tag}.cmake"
        script.write_text(patched)
        return script

    def _run_ffmpeg_cmake(
        self,
        script: Path,
        *,
        explicit_dir: Path | None = None,
    ) -> subprocess.CompletedProcess[str]:
        harness = self.root / "run_ffmpeg.cmake"
        explicit_line = (
            f'set(FFMPEG_PREPARED_BINARIES "{explicit_dir}")\n' if explicit_dir is not None else ""
        )
        harness.write_text(
            f'set(CMAKE_BINARY_DIR "{self.build_dir}")\n'
            'set(CMAKE_SYSTEM_NAME "Darwin")\n'
            'set(CMAKE_SYSTEM_PROCESSOR "arm64")\n'
            f"{explicit_line}"
            f'include("{script}")\n'
            'message(STATUS "RESULT_BINARIES=${FFMPEG_PREPARED_BINARIES}")\n'
        )
        return subprocess.run(
            ["cmake", "-P", str(harness)],
            capture_output=True,
            text=True,
        )

    def test_legacy_unversioned_cache_does_not_block_and_version_switch_isolates(self) -> None:
        # Plant a legacy unversioned _deps/ffmpeg/lib/libavcodec.a cache.
        legacy_lib = self.build_dir / "_deps" / "ffmpeg" / "lib" / "libavcodec.a"
        legacy_lib.parent.mkdir(parents=True, exist_ok=True)
        legacy_lib.write_bytes(b"LEGACY_STALE_FFMPEG")

        # Prepare two fake versioned archives served over local file:// URL.
        srv = self.root / "srv"
        tar_v1 = srv / "v1" / "Darwin-arm64-ffmpeg.tar.gz"
        sha_v1 = _make_fake_ffmpeg_tarball(tar_v1, b"FFMPEG_V1_MARKER")
        script_v1 = self._make_patched_script("v1", sha_v1, f"file://{srv / 'v1'}")

        res1 = self._run_ffmpeg_cmake(script_v1)
        self.assertEqual(res1.returncode, 0, res1.stderr)
        expected_v1 = self.build_dir / "_deps" / "ffmpeg-v1" / "Darwin-arm64-ffmpeg" / "ffmpeg"
        self.assertIn(f"RESULT_BINARIES={expected_v1}", res1.stdout)
        self.assertEqual((expected_v1 / "lib" / "libavcodec.a").read_bytes(), b"FFMPEG_V1_MARKER")

        # Repeat run reuses the exact extracted cache without re-extracting.
        res1_reuse = self._run_ffmpeg_cmake(script_v1)
        self.assertEqual(res1_reuse.returncode, 0, res1_reuse.stderr)
        self.assertIn("Using existing FFmpeg binaries", res1_reuse.stdout)

        # Switching to v2 extracts into its own isolated directory without reusing v1.
        tar_v2 = srv / "v2" / "Darwin-arm64-ffmpeg.tar.gz"
        sha_v2 = _make_fake_ffmpeg_tarball(tar_v2, b"FFMPEG_V2_MARKER")
        script_v2 = self._make_patched_script("v2", sha_v2, f"file://{srv / 'v2'}")

        res2 = self._run_ffmpeg_cmake(script_v2)
        self.assertEqual(res2.returncode, 0, res2.stderr)
        expected_v2 = self.build_dir / "_deps" / "ffmpeg-v2" / "Darwin-arm64-ffmpeg" / "ffmpeg"
        self.assertIn(f"RESULT_BINARIES={expected_v2}", res2.stdout)
        self.assertEqual((expected_v2 / "lib" / "libavcodec.a").read_bytes(), b"FFMPEG_V2_MARKER")

    def test_corrupt_archive_fails_sha256_and_explicit_path_works(self) -> None:
        srv = self.root / "srv_bad"
        bad_tar = srv / "Darwin-arm64-ffmpeg.tar.gz"
        bad_tar.parent.mkdir(parents=True, exist_ok=True)
        bad_tar.write_bytes(b"corrupted-not-a-valid-archive")
        script_bad = self._make_patched_script("vbad", "0" * 64, f"file://{srv}")

        res_bad = self._run_ffmpeg_cmake(script_bad)
        self.assertNotEqual(res_bad.returncode, 0)
        self.assertIn("HASH mismatch", res_bad.stderr)
        self.assertFalse(
            (self.build_dir / "_deps" / "ffmpeg-vbad" / "Darwin-arm64-ffmpeg" / "ffmpeg" / "lib" / "libavcodec.a").exists()
        )

        # Explicit FFMPEG_PREPARED_BINARIES succeeds when valid and fails when missing libavcodec.a.
        explicit_ok = self.root / "custom_ffmpeg"
        (explicit_ok / "lib").mkdir(parents=True)
        (explicit_ok / "lib" / "libavcodec.a").write_bytes(b"CUSTOM")
        res_ok = self._run_ffmpeg_cmake(FFMPEG_CMAKE, explicit_dir=explicit_ok)
        self.assertEqual(res_ok.returncode, 0, res_ok.stderr)
        self.assertIn(f"RESULT_BINARIES={explicit_ok}", res_ok.stdout)

        explicit_missing = self.root / "empty_ffmpeg"
        explicit_missing.mkdir()
        res_missing = self._run_ffmpeg_cmake(FFMPEG_CMAKE, explicit_dir=explicit_missing)
        self.assertNotEqual(res_missing.returncode, 0)
        self.assertIn("missing lib/libavcodec.a", res_missing.stderr)


class SharedGatesConsistencyTests(unittest.TestCase):
    def test_workflows_and_makefile_share_static_gate_and_swift_scratch_path(self) -> None:
        check_sh = (REPO_ROOT / "scripts" / "check.sh").read_text()
        build_sh = (REPO_ROOT / "scripts" / "build.sh").read_text()
        ci_yml = (REPO_ROOT / ".github" / "workflows" / "ci.yml").read_text()
        release_yml = (REPO_ROOT / ".github" / "workflows" / "release.yml").read_text()
        makefile = (REPO_ROOT / "Makefile").read_text()

        self.assertIn("--static-only", check_sh)
        self.assertIn("./scripts/check.sh --static-only", ci_yml)
        self.assertIn("./scripts/check.sh --static-only", release_yml)
        self.assertIn("--install-web-deps", build_sh)
        self.assertIn("./scripts/build.sh --install-web-deps", ci_yml)
        self.assertIn("./scripts/build.sh --install-web-deps", release_yml)

        for name, content in (
            ("check.sh", check_sh),
            ("ci.yml", ci_yml),
            ("release.yml", release_yml),
            ("Makefile", makefile),
        ):
            self.assertIn(".swift-build", content, f"{name} must use unified .swift-build scratch path")
            self.assertNotIn("sync_mizar_shared", content, f"{name} must not reference removed sync lock")


if __name__ == "__main__":
    unittest.main()
