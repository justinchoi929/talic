#!/bin/bash
# 只有 --notarize 会向 Apple 提交安装包。这里不发布到 GitHub。
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C LANG=C LC_CTYPE=C
usage() {
    echo '用法: scripts/package-release.sh [--notarize] <版本号> <构建号> | --resume <公证工作目录>' >&2
    exit 2
}

notarize=false
resume=""
case "${1:-}" in
    --notarize) notarize=true; shift ;;
    --resume)
        [[ $# = 2 && -s "$2/submission.json" ]] || usage
        notarize=true
        resume="$2"
        info="$resume/Talic.app/Contents/Info.plist"
        set -- "$(plutil -extract CFBundleShortVersionString raw "$info")" "$(plutil -extract CFBundleVersion raw "$info")"
        ;;
esac
[[ $# = 2 && "$1" =~ ^[0-9]{1,8}\.[0-9]{1,8}\.[0-9]{1,8}$ && "$2" =~ ^[1-9][0-9]*$ ]] || usage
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
if [[ -z "$resume" && ( -z "$identity" || "$identity" = "$(git config --local --get talic.signingIdentity || true)" ) ]]; then
    echo "请单独设置 TALIC_RELEASE_IDENTITY，不使用本机开发证书。" >&2
    exit 1
fi
test -f "$key" && test ! -L "$key" || exit 1
timestamp=--timestamp=none
if $notarize; then
    profile="${TALIC_NOTARY_PROFILE:-$(git config --local --get talic.notaryProfile || true)}"
    : "${profile:?请先设置 TALIC_NOTARY_PROFILE 或 talic.notaryProfile}"
    xcrun notarytool history --keychain-profile "$profile" --output-format json >/dev/null
    timestamp=--timestamp
fi
mkdir -p .build/release
work="$(mktemp -d "$PWD/.build/release/.build.XXXXXXXX")"
app="$work/Talic.app"
dmg="$work/assets/Talic-$version.dmg"
cleanup_release() {
    if [[ -z "$resume" && -s "$work/submission.json" && -f "$dmg" ]]; then
        echo "已保留公证工作目录 $work" >&2
    else
        find "$work" -depth -delete
    fi
}
trap cleanup_release EXIT
swiftc src/app/Localization.swift src/updates/UpdatePackage.swift scripts/update-tool/main.swift -o "$work/UpdateTool"
public="$("$work/UpdateTool" public-key "$key")"
test "$public" = "$(cat resources/UpdatePublicKey.txt)"
if [[ -f .build/development.key ]] && cmp -s .build/development.key "$key"; then exit 1; fi
mkdir "$work/assets"
if [[ -n "$resume" ]]; then
    # 恢复时只读上次的签名文件和回执，重新签名会改变公证对象。
    ditto "$resume/Talic.app" "$app"
    cp "$resume/assets/Talic-$version.dmg" "$dmg"
    cp "$resume/submission.json" "$work/submission.json"
else
    ./scripts/icon.sh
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
            -file-prefix-map "$PWD"=. -debug-prefix-map "$PWD"=. src/main.swift src/*/*.swift -o "$work/$arch"
        strip -x "$work/$arch"
    done
    exe="$contents/MacOS/Talic"
    lipo -create "$work/arm64" "$work/x86_64" -output "$exe"
    lipo "$exe" -verify_arch arm64 x86_64
    if grep -aFq "$HOME/" "$exe"; then echo "可执行文件含本机路径" >&2; exit 1; fi
    "$work/UpdateTool" check "$app"
    codesign --force --sign "$identity" "$timestamp" --options runtime --entitlements resources/Talic.entitlements "$app"
    codesign --verify --strict --all-architectures --verbose=2 "$app"
    ./scripts/package-dmg.sh "$app" "$dmg"
    if $notarize; then
        codesign --sign "$identity" --timestamp --identifier com.lineknit.Talic.dmg "$dmg"
    fi
fi
if $notarize; then
    ./scripts/notarize.sh "$app" "$dmg" "$profile"
fi
# 公证票据会改变文件内容，生成 ZIP、清单和校验文件必须放在最后。
"$work/UpdateTool" sign "$key" "$app" "$work/assets"
swiftc src/app/Localization.swift src/updates/UpdatePackage.swift src/updates/UpdateInstaller.swift \
    scripts/verify-release/main.swift -o .build/VerifyRelease
.build/VerifyRelease "$work/assets" "$version" "$build" "$feed"
if $notarize; then
    ditto -x -k "$work/assets/Talic-$version.zip" "$work/unpacked"
    xcrun stapler validate "$work/unpacked/Talic.app"
fi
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
if ! $notarize; then echo '本机测试包，未提交 Apple 公证。'; fi
