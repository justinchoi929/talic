#!/bin/bash
# 从同一个签名应用生成手动安装用的磁盘映像。应用内更新继续读取 ZIP。
set -euo pipefail
if [[ $# -ne 2 || "${1##*/}" != Talic.app || "$2" != *.dmg || -e "$2" || -L "$2" ]]; then
    echo '用法: scripts/package-dmg.sh <Talic.app> <新文件.dmg>' >&2
    exit 2
fi
app="$(cd "$1" && pwd -P)"
destination="$(cd "$(dirname "$2")" && pwd -P)/$(basename "$2")"
cd "$(dirname "$0")/.."
test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = com.lineknit.Talic
plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist" >/dev/null
codesign --verify --strict --all-architectures "$app"
lipo "$app/Contents/MacOS/Talic" -verify_arch arm64 x86_64

work="$(mktemp -d "$(dirname "$destination")/.image.XXXXXXXX")"
volume="$work/mounted"
cleanup_disk_image() {
    if [[ -d "$volume" ]]; then
        hdiutil detach "$volume" >/dev/null || return
    fi
    find "$work" -depth -delete
}
trap cleanup_disk_image EXIT
swift scripts/disk-image/Background.swift "$work"
if [[ -n "${DMGBUILD:-}" ]]; then
    builder=("$DMGBUILD")
elif command -v dmgbuild >/dev/null; then
    builder=(dmgbuild)
else
    builder=(uvx --from dmgbuild==2.0.0 dmgbuild)
fi
"${builder[@]}" -s scripts/disk-image/settings.py -D app="$app" -D background="$work/background.png" Talic "$work/Talic.dmg"
hdiutil verify "$work/Talic.dmg"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$volume" "$work/Talic.dmg" >/dev/null
test "$(readlink "$volume/Applications")" = /Applications
test -s "$volume/.background.tiff"
test -s "$volume/.DS_Store"
diff -qr "$app" "$volume/Talic.app"
codesign --verify --strict --all-architectures "$volume/Talic.app"
hdiutil detach "$volume" >/dev/null
mv "$work/Talic.dmg" "$destination"
