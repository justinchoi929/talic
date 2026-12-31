#!/bin/bash
# 磁盘映像和内部应用共用一次提交。ZIP 使用另行附上票据的同一份应用。
set -euo pipefail
if [[ $# -ne 3 || "${1##*/}" != Talic.app || "$2" != *.dmg || -z "$3" ]]; then
    echo '用法: scripts/notarize.sh <Talic.app> <磁盘映像.dmg> <钥匙串配置名>' >&2
    exit 2
fi
app="$1"
dmg="$2"
profile="$3"
work="$(dirname "$app")"
receipt="$work/submission.json"
requirement='anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'
codesign --verify --strict --all-architectures -R="$requirement and identifier \"com.lineknit.Talic\"" "$app"
codesign --verify --strict -R="$requirement and identifier \"com.lineknit.Talic.dmg\"" "$dmg"

if [[ ! -e "$receipt" ]]; then
    xcrun notarytool submit "$dmg" --keychain-profile "$profile" --output-format json > "$receipt.tmp"
    mv "$receipt.tmp" "$receipt"
fi
id="$(plutil -extract id raw -o - "$receipt")"
echo "Apple 公证编号 $id"
if ! xcrun notarytool wait "$id" --keychain-profile "$profile" --output-format json > "$work/status.json"; then
    xcrun notarytool info "$id" --keychain-profile "$profile" --output-format json > "$work/status.json"
fi
result="$(plutil -extract status raw -o - "$work/status.json")"
if [[ "$result" != Accepted ]]; then
    echo "Apple 公证状态 $result" >&2
    if [[ "$result" = Invalid || "$result" = Rejected ]]; then
        xcrun notarytool log "$id" --keychain-profile "$profile" >&2
    fi
    exit 1
fi
for item in "$dmg" "$app"; do
    xcrun stapler staple "$item"
    xcrun stapler validate "$item"
    codesign --verify --strict --all-architectures "$item"
done
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
spctl --assess --type execute --verbose=2 "$app"
