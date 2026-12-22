#!/bin/bash
set -euo pipefail

# Safe C++ test runner that strictly isolates HOME so tests never touch host user state.
# By default, performs a fast incremental C++ build (without Web UI) before running so
# edited C++ sources or tests never execute a stale test_mizar binary.

MIZAR_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${MIZAR_BUILD_DIR:-$MIZAR_DIR/build}"
SKIP_BUILD=false
GTEST_ARGS=()

while [ "$#" -gt 0 ]; do
    case "$1" in
        --no-build) SKIP_BUILD=true ;;
        --)
            shift
            GTEST_ARGS+=("$@")
            break
            ;;
        *) GTEST_ARGS+=("$1") ;;
    esac
    shift
done

if [ "$SKIP_BUILD" = false ] || [ ! -x "$BUILD_DIR/tests/test_mizar" ]; then
    MIZAR_BUILD_TESTS=ON "$MIZAR_DIR/scripts/build.sh" --no-web
fi

TEST_HOME="$(mktemp -d /tmp/mizar-test-home.XXXXXX)"
trap 'rm -rf "$TEST_HOME"' EXIT

echo "Running C++ tests with isolated HOME=$TEST_HOME ..."
if [ "${#GTEST_ARGS[@]}" -gt 0 ]; then
    HOME="$TEST_HOME" "$BUILD_DIR/tests/test_mizar" "${GTEST_ARGS[@]}"
else
    HOME="$TEST_HOME" "$BUILD_DIR/tests/test_mizar"
fi
