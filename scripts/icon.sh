#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc sources/talic/app/Localization.swift sources/talic/ui/Artwork.swift scripts/Icon.swift -o .build/Icon
.build/Icon .build/Talic.iconset
iconutil -c icns .build/Talic.iconset -o .build/Talic.icns
