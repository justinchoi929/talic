#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
work="$(mktemp -d "$PWD/.build/update-tests.XXXXXXXX")"
trap 'find "$work" -depth -delete' EXIT
swiftc -Osize -whole-module-optimization sources/talic/app/Localization.swift sources/talic/updates/*.swift tests/update-fixture/main.swift -o "$work/Talic"
cp -R resources/*.lproj "$work/"
swiftc sources/talic/app/Localization.swift sources/talic/updates/UpdatePackage.swift scripts/update-tool/main.swift -o "$work/UpdateTool"
public="$("$work/UpdateTool" dev-key "$work/testing.key")"
identifier="com.lineknit.Talic.Check.$(uuidgen)"
bundle() {
    local app="$1" build="$2" info="$1/Contents/Info.plist"
    mkdir -p "$app/Contents/MacOS"
    cp "$work/Talic" "$app/Contents/MacOS/Talic"
    cp resources/Info.plist "$info"
    mkdir -p "$app/Contents/Resources"
    cp -R resources/*.lproj "$app/Contents/Resources/"
    plutil -replace CFBundleIdentifier -string "$identifier.$scenario" "$info"
    plutil -replace CFBundleVersion -string "$build" "$info"
    plutil -insert TalicUpdatePublicKey -string "$public" "$info"
    if [[ "$scenario" = incompatible && "$build" = 2 ]]; then
        plutil -replace LSMinimumSystemVersion -string 999.0 "$info"
    fi
    codesign --force --sign - --options runtime "$app" 2>/dev/null
    if [[ "$scenario" = invalid && "$build" = 2 ]]; then
        printf 'damaged\n' >> "$app/Contents/MacOS/Talic"
    fi
}

wait_for_event() {
    local event="$1"
    for ((n=0;n<450;n++)); do
        if [[ -f "$base/$event" ]]; then return; fi
        if [[ -f "$base/failed" || -f "$base/timeout" ]]; then break; fi
        sleep 0.08
    done
    echo "未收到 $scenario 的 $event" >&2
    ls -a "$base" >&2
    if [[ -f "$base/error" ]]; then cat "$base/error" >&2; fi
    exit 1
}

if [[ "$#" -eq 0 ]]; then set -- normal offline changed invalid incompatible rollback; fi
for scenario in "$@"; do
    case "$scenario" in normal|offline|changed|invalid|incompatible|rollback) ;; *) exit 2 ;; esac
    base="$work/$scenario"
    live="$base/Talic.app"
    bundle "$live" 1
    bundle "$base/new/Talic.app" 2
    "$work/UpdateTool" sign "$work/testing.key" "$base/new/Talic.app" "$base/Updates"
    open -g -n "$live"
    if [[ "$scenario" = offline ]]; then
        wait_for_event downloaded
        test ! -e "$base/quitting"
        mv "$base/Updates" "$base/Unavailable"
        sleep 0.4
        open -g -n "$live"
    fi
    expected=1
    case "$scenario" in
        normal|offline)
            wait_for_event finished
            test -e "$base/verified"
            test -e "$base/quitting"
            test ! -f "$base/.talic-cache/pending.plist"
            test "$(cat "$base/quitting")" != "$(cat "$base/updated")"
            expected=2 ;;
        changed|invalid)
            wait_for_event invalid
            test ! -e "$base/quitting" ;;
        incompatible)
            wait_for_event incompatible
            test ! -e "$base/quitting" ;;
        rollback)
            wait_for_event restored
            test -e "$base/quitting"
            test -e "$base/new-started"
            test ! -f "$base/.talic-cache/pending.plist" ;;
    esac
    test -e "$base/offered"
    test "$(plutil -extract CFBundleVersion raw "$live/Contents/Info.plist")" = "$expected"
    codesign --verify --strict "$live"
    for ((n=0;n<40;n++)); do
        [[ -z "$(find "$base" -name '.talic-stage-*' -print -quit)" ]] && break
        sleep 0.05
    done
    test -z "$(find "$base" -name '.talic-stage-*' -print -quit)"
    echo "✓ $scenario"
done
