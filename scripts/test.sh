#!/bin/bash
set -euo pipefail

# Safe C++ test runner that strictly isolates HOME so tests never touch host user state.

MIZAR_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${MIZAR_BUILD_DIR:-$MIZAR_DIR/build}"
TEST_HOME="$(mktemp -d /tmp/mizar-test-home.XXXXXX)"
trap 'rm -rf "$TEST_HOME"' EXIT

if [ ! -x "$BUILD_DIR/tests/test_mizar" ]; then
    echo "test_mizar executable not found at $BUILD_DIR/tests/test_mizar."
    echo "Building tests first via scripts/build.sh..."
    MIZAR_BUILD_TESTS=ON "$MIZAR_DIR/scripts/build.sh" --no-web
fi

echo "Running C++ tests with isolated HOME=$TEST_HOME ..."
HOME="$TEST_HOME" "$BUILD_DIR/tests/test_mizar" "$@"
