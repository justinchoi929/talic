#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/icon.sh
mkdir -p .build/development
app=".build/development/Talic.app"
swiftc sources/talic/app/Localization.swift sources/talic/updates/UpdatePackage.swift scripts/update-tool/main.swift -o .build/UpdateTool
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" -Osize -whole-module-optimization \
  sources/talic/main.swift sources/talic/*/*.swift -o .build/Talic
cp .build/Talic "$app/Contents/MacOS/Talic"
cp .build/Talic.icns "$app/Contents/Resources/Talic.icns"
cp LICENSE "$app/Contents/Resources/"
cp resources/Info.plist "$app/Contents/Info.plist"
for folder in resources/*.lproj; do
    plutil -lint "$folder"/*.strings
    cp -R "$folder" "$app/Contents/Resources/"
    cp -R "$folder" .build/
done
info="$app/Contents/Info.plist"
# 默认构建只检查旁边的本地测试目录。配置 HTTPS 时必须同时指定公钥。
if [[ -n "${TALIC_UPDATE_FEED:-}" ]]; then
  [[ "$TALIC_UPDATE_FEED" = https://* ]] || { echo "更新地址必须使用 HTTPS" >&2; exit 1; }
  public="${TALIC_UPDATE_PUBLIC_KEY:?配置更新源时须提供公钥}"
  plutil -insert TalicUpdateFeed -string "$TALIC_UPDATE_FEED" "$info"
else
  public="$(.build/UpdateTool dev-key .build/development.key)"
fi
plutil -insert TalicUpdatePublicKey -string "$public" "$info"
plutil -lint "$app/Contents/Info.plist"
.build/UpdateTool check "$PWD/$app"
# 显式指定的身份优先。开发签名仅从当前仓库的本地配置读取，配置错误时让签名失败。
identity="${TALIC_SIGN_IDENTITY:-}"
if [[ -z "$identity" && -e .git ]]; then
  identity="$(git config --local --get talic.signingIdentity || true)"
fi
codesign --force --sign "${identity:--}" --timestamp=none --options runtime --entitlements resources/Talic.entitlements "$app"
codesign --verify --strict --verbose=2 "$app"
# 原位重新构建时也更新包目录时间，让访达识别新的图标。
touch "$app"
du -Ash "$app"
