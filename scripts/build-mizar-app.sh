#!/bin/bash
set -euo pipefail

# Build-only bundler for Mizar.app inside the local checkout's build/ directory.
# Never modifies ~/.local/share/lumen, ~/.config/sunshine, LaunchAgents, or running services.

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${LUMEN_BUILD_DIR:-$REPO_DIR/build}"
APP_OUT="$BUILD_DIR/Mizar.app"
MIZAR_PKG="$REPO_DIR/macos/MizarApp"
BUNDLE_ID="${MIZAR_BUNDLE_ID:-io.github.trimbit.mizar}"
APP_VERSION="${MIZAR_APP_VERSION:-0.3.0}"
SIGN_IDENTITY="${MIZAR_SIGNING_IDENTITY:--}"
SKIP_CORE=false
NO_WEB=false

usage() {
    cat <<'EOF'
Usage: ./scripts/build-mizar-app.sh [options]

Builds the native SwiftUI Mizar.app server shell wrapping mizar-core and vd_helper
strictly into build/Mizar.app.

Options:
  --skip-core             Reuse existing build/lumen and build/vd_helper
  --no-web                Build C++ core without rebuilding the Web UI
  --bundle-id <id>        Override CFBundleIdentifier (default: io.github.trimbit.mizar)
  --version <ver>         Override CFBundleShortVersionString (default: 0.3.0)
  --sign-identity <id>    Codesign identity (default: ad-hoc "-")
  -h, --help              Show this help message
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --skip-core) SKIP_CORE=true ;;
        --no-web) NO_WEB=true ;;
        --bundle-id) shift; BUNDLE_ID="$1" ;;
        --version) shift; APP_VERSION="$1" ;;
        --sign-identity) shift; SIGN_IDENTITY="$1" ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; echo "error: unknown option: $1" >&2; exit 1 ;;
    esac
    shift
done

if [ "$SKIP_CORE" = false ]; then
    CORE_ARGS=()
    if [ "$NO_WEB" = true ]; then
        CORE_ARGS+=(--no-web)
    fi
    LUMEN_BUILD_DIR="$BUILD_DIR" "$REPO_DIR/scripts/build.sh" ${CORE_ARGS[@]+"${CORE_ARGS[@]}"}
fi

[ -x "$BUILD_DIR/lumen" ] || { echo "error: missing $BUILD_DIR/lumen" >&2; exit 1; }
[ -x "$BUILD_DIR/vd_helper" ] || { echo "error: missing $BUILD_DIR/vd_helper" >&2; exit 1; }

echo "[Mizar] Building SwiftUI host shell (release)..."
swift build -c release --package-path "$MIZAR_PKG"
MIZAR_BIN_DIR="$(swift build -c release --package-path "$MIZAR_PKG" --show-bin-path)"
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
mkdir -p "$STAGE_APP/Contents/MacOS" "$STAGE_APP/Contents/Resources"

cp -f "$MIZAR_PKG/Resources/Info.plist" "$STAGE_APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$STAGE_APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$APP_VERSION" "$STAGE_APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$APP_VERSION" "$STAGE_APP/Contents/Info.plist"
plutil -lint "$STAGE_APP/Contents/Info.plist" >/dev/null

cp -f "$ICNS_PATH" "$STAGE_APP/Contents/Resources/Mizar.icns"
cp -f "$MIZAR_BIN" "$STAGE_APP/Contents/MacOS/Mizar"
cp -f "$BUILD_DIR/lumen" "$STAGE_APP/Contents/MacOS/mizar-core"
cp -f "$BUILD_DIR/vd_helper" "$STAGE_APP/Contents/MacOS/vd_helper"
chmod +x "$STAGE_APP/Contents/MacOS/Mizar" "$STAGE_APP/Contents/MacOS/mizar-core" "$STAGE_APP/Contents/MacOS/vd_helper"

if [ -d "$BUILD_DIR/assets" ]; then
    mkdir -p "$STAGE_APP/Contents/Resources/assets"
    cp -Rf "$BUILD_DIR/assets/." "$STAGE_APP/Contents/Resources/assets/"
fi

# Sign inside-out for single-bundle TCC inheritance
SIGN_ARGS=(--force --sign "$SIGN_IDENTITY")
if [ "$SIGN_IDENTITY" = "-" ]; then
    SIGN_ARGS+=(--timestamp=none)
fi
codesign "${SIGN_ARGS[@]}" "$STAGE_APP/Contents/MacOS/vd_helper"
codesign "${SIGN_ARGS[@]}" "$STAGE_APP/Contents/MacOS/mizar-core"
codesign "${SIGN_ARGS[@]}" "$STAGE_APP/Contents/MacOS/Mizar"
codesign "${SIGN_ARGS[@]}" "$STAGE_APP"
codesign --verify --deep --strict "$STAGE_APP"

rm -rf "$APP_OUT"
mv "$STAGE_APP" "$APP_OUT"
echo "[Mizar] Built app bundle: $APP_OUT (Bundle ID: $BUNDLE_ID, version: $APP_VERSION)"
