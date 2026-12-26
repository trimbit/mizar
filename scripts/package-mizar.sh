#!/bin/bash
# Package an already verified Mizar.app. Never install or launch the app.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
build="${MIZAR_BUILD_DIR:-$root/build}"
app="$build/Mizar.app"
tag="${1:-v$(tr -d '[:space:]' < "$root/VERSION.txt")-local}"
dist="${2:-$build/dist}"
[[ "$tag" =~ ^v([0-9]+\.[0-9]+\.[0-9]+)(-[0-9A-Za-z.-]+)?$ ]] || { echo "Invalid Mizar tag" >&2; exit 1; }
version="${BASH_REMATCH[1]}"
[[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" == "$version" ]] || {
    echo "Mizar.app version does not match $tag" >&2; exit 1
}
codesign --verify --deep --strict "$app"
mkdir -p "$dist"
dist="$(cd "$dist" && pwd)"
work="$(mktemp -d "$dist/.mizar-package.XXXXXX")"
mounted=false
cleanup() {
    if $mounted; then
        hdiutil detach "$work/mounted" >/dev/null || return 1
    fi
    rm -rf "$work"
}
trap cleanup EXIT
name="Mizar-$tag-macos-arm64"
mkdir "$work/stage" "$work/mounted"
ditto "$app" "$work/stage/Mizar.app"
ln -s /Applications "$work/stage/Applications"
hdiutil create -quiet -volname "Mizar $tag" -srcfolder "$work/stage" -format UDZO "$work/$name.dmg"
hdiutil verify -quiet "$work/$name.dmg"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$work/mounted" "$work/$name.dmg"
mounted=true
[[ "$(readlink "$work/mounted/Applications")" == /Applications ]]
codesign --verify --deep --strict "$work/mounted/Mizar.app"
hdiutil detach "$work/mounted" >/dev/null
mounted=false
ditto -c -k --sequesterRsrc --keepParent "$app" "$work/$name.zip"
ditto -x -k "$work/$name.zip" "$work/unpacked"
codesign --verify --deep --strict "$work/unpacked/Mizar.app"
(
    cd "$work"
    shasum -a 256 "$name.dmg" "$name.zip" > SHA256SUMS.txt
    mv "$name.dmg" "$name.zip" SHA256SUMS.txt "$dist/"
)
(cd "$dist" && shasum -a 256 -c SHA256SUMS.txt)
echo "[Mizar] Verified DMG, ZIP and checksums in $dist"
