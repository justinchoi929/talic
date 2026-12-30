#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc Sources/Talic/App/Localization.swift Sources/Talic/UI/Artwork.swift Scripts/Icon.swift -o .build/Icon
.build/Icon .build/Talic.iconset
iconutil -c icns .build/Talic.iconset -o .build/Talic.icns
