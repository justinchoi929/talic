#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p .build
work="$(mktemp -d "$PWD/.build/paste-tests.XXXXXXXX")"
trap 'find "$work" -depth -delete' EXIT
identifier="com.lineknit.Talic.Check.$(uuidgen)"
bundle() {
    local name="$1" app="$work/$1.app"
    mkdir -p "$app/Contents/MacOS"
    mv "$work/$name" "$app/Contents/MacOS/$name"
    plutil -create xml1 "$app/Contents/Info.plist"
    plutil -insert CFBundleIdentifier -string "$identifier.$name" "$app/Contents/Info.plist"
    plutil -insert CFBundleExecutable -string "$name" "$app/Contents/Info.plist"
    plutil -insert CFBundlePackageType -string APPL "$app/Contents/Info.plist"
    plutil -insert LSUIElement -bool true "$app/Contents/Info.plist"
    codesign --force --sign - --options runtime "$app"
}
swiftc -warnings-as-errors tests/paste-fixture/Receiver.swift -o "$work/Receiver"
bundle Receiver
swiftc -warnings-as-errors -whole-module-optimization sources/talic/*/*.swift tests/paste-fixture/main.swift -o "$work/Driver"
cp "$work/Driver" "$work/Untrusted"
mkdir -p "$work/Untrusted.app/Contents/Resources"
cp -R resources/*.lproj "$work/"
cp -R resources/*.lproj "$work/Untrusted.app/Contents/Resources/"
bundle Untrusted

# 先用全新标识的应用验证无权限路径，再用测试宿主已有的权限验证跨应用粘贴。
open -g -n -W "$work/Untrusted.app"
cat "$work/result"
grep -q '^✓' "$work/result"
"$work/Driver" "$work"
