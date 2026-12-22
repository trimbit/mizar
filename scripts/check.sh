#!/bin/bash
set -euo pipefail

# Unified local & CI verification gate for Mizar.
# Runs static checks and all unit test suites (C++, Swift, Web) without modifying host user state.

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_DIR"

RUN_PACKAGE=false
STATIC_ONLY=false
CPP_GTEST_FILTER=""

usage() {
    cat <<'EOF'
Usage: ./scripts/check.sh [options]

Runs Mizar's full engineering quality gate:
  1. Shell syntax checks (bash -n, plus shellcheck when installed) & Python script tests
  2. Version SSOT consistency check (VERSION.txt vs package.json vs Info.plist)
  3. Web TypeScript typecheck (vue-tsc --noEmit) & Web unit tests (node:test)
  4. Swift host shell unit tests (swift test --package-path macos/MizarApp)
  5. C++ core build & isolated-HOME GoogleTest suite
  6. Optional Mizar.app bundle packaging & codesign verification (--package)

Options:
  --static-only             Run only steps 1-2 (shell/Python gates + VERSION/macOS 15 baseline)
  --package                 Also build and verify build/Mizar.app
  --gtest-filter <filter>   Pass --gtest_filter=<filter> to test_mizar
  -h, --help                Show this help message
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --static-only) STATIC_ONLY=true ;;
        --package) RUN_PACKAGE=true ;;
        --gtest-filter)
            [ "$#" -ge 2 ] || { echo "error: --gtest-filter requires a value" >&2; exit 1; }
            shift; CPP_GTEST_FILTER="$1" ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; echo "error: unknown option: $1" >&2; exit 1 ;;
    esac
    shift
done

echo "[check] 1/5 Shell & Python script checks..."
bash -n scripts/*.sh
if command -v shellcheck >/dev/null 2>&1; then
    shellcheck -S warning scripts/*.sh
fi
python3 -B -m unittest discover -s tests/scripts -p 'test_*.py'

echo "[check] 2/5 Version & macOS 15.0 baseline check..."
python3 - <<'PY'
import json, plistlib, re
from pathlib import Path

version = Path("VERSION.txt").read_text().strip()
assert re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version), (
    f"VERSION.txt ({version!r}) must be MAJOR.MINOR.PATCH"
)

pkg_ver = json.loads(Path("package.json").read_text())["version"]
assert pkg_ver == version, f"package.json version ({pkg_ver}) != VERSION.txt ({version})"

plist = plistlib.loads(Path("macos/MizarApp/Resources/Info.plist").read_bytes())
for key in ("CFBundleShortVersionString", "CFBundleVersion"):
    assert plist[key] == version, f"Info.plist {key} ({plist[key]}) != VERSION.txt ({version})"

ls_min = plist.get("LSMinimumSystemVersion")
assert ls_min == "15.0", f"Info.plist LSMinimumSystemVersion ({ls_min!r}) != '15.0'"

pkg_swift = Path("macos/MizarApp/Package.swift").read_text()
assert ".macOS(.v15)" in pkg_swift, "macos/MizarApp/Package.swift must declare .macOS(.v15)"

print(f"  VERSION.txt={version} matches package.json/Info.plist; macOS 15.0 baseline verified")
PY

if [ "$STATIC_ONLY" = true ]; then
    echo "[check] Static & baseline checks passed."
    exit 0
fi

echo "[check] 3/5 Web TypeScript typecheck & unit tests..."
npm run typecheck
npm test

echo "[check] 4/5 Swift MizarCoreTests..."
BUILD_DIR="${MIZAR_BUILD_DIR:-$REPO_DIR/build}"
swift test --package-path macos/MizarApp --scratch-path "$BUILD_DIR/.swift-build"

echo "[check] 5/5 C++ build & isolated-HOME unit tests..."
./scripts/build.sh
if [ -n "$CPP_GTEST_FILTER" ]; then
    ./scripts/test.sh --no-build "--gtest_filter=$CPP_GTEST_FILTER"
else
    ./scripts/test.sh --no-build
fi

if [ "$RUN_PACKAGE" = true ]; then
    BUILD_DIR="${MIZAR_BUILD_DIR:-$REPO_DIR/build}"
    echo "[check] Packaging & verifying $BUILD_DIR/Mizar.app..."
    ./scripts/build-mizar-app.sh --skip-core
    codesign --verify --deep --strict "$BUILD_DIR/Mizar.app"
    ./scripts/smoke-test-app.sh --app "$BUILD_DIR/Mizar.app"
fi

echo "[check] All Mizar checks passed."
