#!/bin/bash
# 只在本机生成发布文件。应用签名和更新清单使用各自独立的密钥。
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C LANG=C LC_CTYPE=C
if [[ $# -ne 2 || ! "$1" =~ ^[0-9]{1,8}\.[0-9]{1,8}\.[0-9]{1,8}$ || ! "$2" =~ ^[1-9][0-9]*$ ]]; then
    echo '用法: scripts/package-release.sh <版本号> <构建号>' >&2
    exit 2
fi
version="$1"
build="$2"
feed="https://github.com/lineknit/talic/releases/latest/download/latest.json"
identity="${TALIC_RELEASE_IDENTITY:-$(git config --local --get talic.releaseIdentity || true)}"
key="${TALIC_RELEASE_UPDATE_KEY:-$HOME/Library/Application Support/Talic Signing/updates.key}"
if [[ -z "${DEVELOPER_DIR:-}" && -x .build/CommandLineTools/usr/bin/swiftc ]]; then
    export DEVELOPER_DIR="$PWD/.build/CommandLineTools"
fi
sdk="${TALIC_SDKROOT:-$(xcrun --show-sdk-path)}"
destination="$PWD/.build/release/$version"
if [[ -e "$destination" ]]; then echo "已存在 $destination，请先检查旧包。" >&2; exit 1; fi
if [[ -z "$identity" || "$identity" = "$(git config --local --get talic.signingIdentity || true)" ]]; then
    echo "请单独设置 TALIC_RELEASE_IDENTITY，不使用本机开发证书。" >&2
    exit 1
fi
test -f "$key" && test ! -L "$key" || exit 1
mkdir -p .build/release
work="$(mktemp -d "$PWD/.build/release/.build.XXXXXXXX")"
trap 'find "$work" -depth -delete' EXIT
swiftc sources/talic/app/Localization.swift sources/talic/updates/UpdatePackage.swift scripts/update-tool/main.swift -o "$work/UpdateTool"
public="$("$work/UpdateTool" public-key "$key")"
test "$public" = "$(cat resources/UpdatePublicKey.txt)"
if [[ -f .build/development.key ]] && cmp -s .build/development.key "$key"; then exit 1; fi
./scripts/icon.sh
app="$work/Talic.app"
contents="$app/Contents"
info="$contents/Info.plist"
mkdir -p "$contents/MacOS" "$contents/Resources"
cp resources/Info.plist "$info"
cp .build/Talic.icns "$contents/Resources/"
cp LICENSE "$contents/Resources/"
for lang in en zh-Hans; do
    folder="$contents/Resources/$lang.lproj"
    mkdir "$folder"
    cp "resources/$lang.lproj/Localizable.strings" "resources/$lang.lproj/InfoPlist.strings" "$folder/"
    plutil -lint "$folder"/*.strings
done
plutil -remove TalicDevelopment "$info"
plutil -insert CFBundleShortVersionString -string "$version" "$info"
plutil -replace CFBundleVersion -string "$build" "$info"
plutil -insert TalicUpdatePublicKey -string "$public" "$info"
plutil -insert TalicUpdateFeed -string "$feed" "$info"
plutil -lint "$info"
for arch in arm64 x86_64; do
    swiftc -sdk "$sdk" -swift-version 5 -target "$arch-apple-macosx13.0" -Osize -whole-module-optimization \
        -file-prefix-map "$PWD"=. -debug-prefix-map "$PWD"=. sources/talic/main.swift sources/talic/*/*.swift -o "$work/$arch"
    strip -x "$work/$arch"
done
exe="$contents/MacOS/Talic"
lipo -create "$work/arm64" "$work/x86_64" -output "$exe"
lipo "$exe" -verify_arch arm64 x86_64
if grep -aFq "$HOME/" "$exe"; then echo "可执行文件含本机路径" >&2; exit 1; fi
"$work/UpdateTool" check "$app"
codesign --force --sign "$identity" --timestamp=none --options runtime --entitlements resources/Talic.entitlements "$app"
codesign --verify --strict --all-architectures --verbose=2 "$app"
"$work/UpdateTool" sign "$key" "$app" "$work/assets"
swiftc sources/talic/app/Localization.swift sources/talic/updates/UpdatePackage.swift sources/talic/updates/UpdateInstaller.swift \
    scripts/verify-release/main.swift -o .build/VerifyRelease
.build/VerifyRelease "$work/assets" "$version" "$build" "$feed"
./scripts/package-dmg.sh "$app" "$work/assets/Talic-$version.dmg"
(
    cd "$work/assets"
    files=("Talic-$version.dmg" "Talic-$version.zip" latest.json)
    # 已发布的首版只会从固定地址获取更高构建号的更新。
    if [[ "$build" != 1 ]]; then
        ln "Talic-$version.zip" Talic.zip
        files+=(Talic.zip)
    fi
    shasum -a 256 "${files[@]}" > "Talic-$version-sha256.txt"
    shasum -a 256 -c "Talic-$version-sha256.txt"
)
mv "$work/assets" "$destination"
du -h "$destination"/*
