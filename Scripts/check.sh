#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/checks
cp -R Resources/*.lproj .build/checks/
./Scripts/icon.sh
swiftc -D CHECKS -swift-version 5 -target "$(uname -m)-apple-macosx13.0" -O -whole-module-optimization \
  Sources/Talic/*/*.swift Tests/*.swift -o .build/checks/TalicChecks
.build/checks/TalicChecks "$@"
