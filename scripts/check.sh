#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/checks
cp -R resources/*.lproj .build/checks/
./scripts/icon.sh
swiftc -D CHECKS -swift-version 5 -target "$(uname -m)-apple-macosx13.0" -O -whole-module-optimization \
  sources/talic/*/*.swift tests/*.swift -o .build/checks/TalicChecks
.build/checks/TalicChecks "$@"
