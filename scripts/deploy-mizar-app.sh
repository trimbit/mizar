#!/bin/bash
set -euo pipefail

# Explicit, safe deployer for Mizar.app.
# Never invoked automatically by build-mizar-app.sh.
# Never touches ~/Library/Application Support/Mizar or paired client state.

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE_APP="${MIZAR_BUILD_DIR:-$REPO_DIR/build}/Mizar.app"
TARGET_APP="/Applications/Mizar.app"
BACKUP_DIR=""
DRY_RUN=false

usage() {
    cat <<'EOF'
Usage: ./scripts/deploy-mizar-app.sh [options]

Safely deploys a built and signed Mizar.app bundle using same-volume staging,
timestamped backup of any existing target, atomic swap with rollback, and
post-deploy codesign verification.

Options:
  --source <path>       Source bundle (default: build/Mizar.app)
  --target <path>       Destination bundle (default: /Applications/Mizar.app)
  --backup-dir <dir>    Directory for timestamped backup (default: sibling of target)
  --dry-run             Validate inputs and print planned actions without modifying target
  -h, --help            Show this help message
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --source)
            [ "$#" -ge 2 ] || { echo "error: --source requires a value" >&2; exit 1; }
            shift; SOURCE_APP="$1" ;;
        --target)
            [ "$#" -ge 2 ] || { echo "error: --target requires a value" >&2; exit 1; }
            shift; TARGET_APP="$1" ;;
        --backup-dir)
            [ "$#" -ge 2 ] || { echo "error: --backup-dir requires a value" >&2; exit 1; }
            shift; BACKUP_DIR="$1" ;;
        --dry-run) DRY_RUN=true ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; echo "error: unknown option: $1" >&2; exit 1 ;;
    esac
    shift
done

[ -d "$SOURCE_APP" ] || { echo "error: source bundle not found: $SOURCE_APP" >&2; exit 1; }
case "$TARGET_APP" in
    *.app) ;;
    *) echo "error: target must end in .app: $TARGET_APP" >&2; exit 1 ;;
esac

for rel in \
    "Contents/Info.plist" \
    "Contents/MacOS/Mizar" \
    "Contents/MacOS/mizar-core" \
    "Contents/MacOS/vd_helper" \
    "Contents/Resources/Mizar.icns" \
    "Contents/Resources/assets/web/index.html" \
    "Contents/Resources/assets/web/play.html"; do
    if [ ! -e "$SOURCE_APP/$rel" ]; then
        echo "error: source bundle missing $rel" >&2
        exit 1
    fi
done

echo "[Mizar Deploy] Verifying source bundle signature..."
codesign --verify --deep --strict "$SOURCE_APP"

TARGET_PARENT="$(dirname "$TARGET_APP")"
TARGET_NAME="$(basename "$TARGET_APP")"
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
if [ -n "$BACKUP_DIR" ]; then
    BACKUP_PATH="$BACKUP_DIR/${TARGET_NAME}.backup-${TIMESTAMP}"
else
    BACKUP_PATH="${TARGET_APP}.backup-${TIMESTAMP}"
fi
STAGE_PATH="${TARGET_PARENT}/.${TARGET_NAME}.stage.$$"

if [ "$DRY_RUN" = true ]; then
    echo "[Mizar Deploy] Dry run:"
    echo "  source: $SOURCE_APP"
    echo "  target: $TARGET_APP"
    if [ -e "$TARGET_APP" ]; then
        echo "  backup: $BACKUP_PATH"
    else
        echo "  backup: (target does not exist)"
    fi
    echo "  stage:  $STAGE_PATH"
    exit 0
fi

[ -d "$TARGET_PARENT" ] || mkdir -p "$TARGET_PARENT"
if [ ! -w "$TARGET_PARENT" ]; then
    echo "error: target directory is not writable: $TARGET_PARENT" >&2
    exit 1
fi
if [ -n "$BACKUP_DIR" ]; then
    mkdir -p "$BACKUP_DIR"
    if [ ! -w "$BACKUP_DIR" ]; then
        echo "error: backup directory is not writable: $BACKUP_DIR" >&2
        exit 1
    fi
fi

cleanup() {
    rm -rf "$STAGE_PATH"
}
trap cleanup EXIT

echo "[Mizar Deploy] Staging copy to $STAGE_PATH..."
ditto "$SOURCE_APP" "$STAGE_PATH"
codesign --verify --deep --strict "$STAGE_PATH"

BACKUP_CREATED=false
if [ -e "$TARGET_APP" ]; then
    echo "[Mizar Deploy] Backing up existing bundle to $BACKUP_PATH..."
    mv "$TARGET_APP" "$BACKUP_PATH"
    BACKUP_CREATED=true
fi

if ! mv "$STAGE_PATH" "$TARGET_APP"; then
    echo "error: failed to move staged bundle into $TARGET_APP" >&2
    if [ "$BACKUP_CREATED" = true ] && [ -e "$BACKUP_PATH" ]; then
        echo "[Mizar Deploy] Rolling back backup..." >&2
        mv "$BACKUP_PATH" "$TARGET_APP"
    fi
    exit 1
fi

if ! codesign --verify --deep --strict "$TARGET_APP"; then
    echo "error: post-deploy signature verification failed" >&2
    if [ "$BACKUP_CREATED" = true ] && [ -e "$BACKUP_PATH" ]; then
        echo "[Mizar Deploy] Rolling back backup..." >&2
        rm -rf "$TARGET_APP"
        mv "$BACKUP_PATH" "$TARGET_APP"
    fi
    exit 1
fi

echo "[Mizar Deploy] Deployed successfully to $TARGET_APP"
if [ "$BACKUP_CREATED" = true ]; then
    echo "[Mizar Deploy] Previous bundle backed up at $BACKUP_PATH"
fi
