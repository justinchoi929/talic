#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source=".build/development/Talic.app"
output="$(mktemp -d .build/verify.XXXXXXXX)"
# 打包检查只用临时文件，测试结束后不留下发布包。
trap 'find "$output" -depth -delete' EXIT
archive="$output/test.zip"
ditto -c -k --keepParent "$source" "$archive"
ditto -x -k "$archive" "$output"
app="$output/Talic.app"
codesign --verify --strict --verbose=2 "$app"
plutil -lint "$app/Contents/Info.plist"
test "$(plutil -extract LSUIElement raw "$app/Contents/Info.plist")" = "true"
test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = "com.lineknit.Talic"
test -n "$(plutil -extract NSMicrophoneUsageDescription raw "$app/Contents/Info.plist")"
codesign -d --xml --entitlements - "$app" > "$output/entitlements.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.device.audio-input' "$output/entitlements.plist")" = "true"
test -x "$app/Contents/MacOS/Talic"
test -s "$app/Contents/Resources/Talic.icns"
cmp "$source/Contents/MacOS/Talic" "$app/Contents/MacOS/Talic"
cmp "$source/Contents/Resources/Talic.icns" "$app/Contents/Resources/Talic.icns"
cmp LICENSE "$app/Contents/Resources/LICENSE"
for lang in en zh-Hans; do
    for table in Localizable InfoPlist; do
        f="Contents/Resources/$lang.lproj/$table.strings"
        cmp "$source/$f" "$app/$f"
        plutil -lint "$app/$f"
    done
done
file "$app/Contents/MacOS/Talic"
du -Ash "$archive"
