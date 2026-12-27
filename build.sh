#!/bin/bash
set -eu
cd "$(dirname "$0")"
export CLANG_MODULE_CACHE_PATH="$(mktemp -d)"
trap 'rm -rf "$CLANG_MODULE_CACHE_PATH"' EXIT
compile() { xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -warnings-as-errors "$@"; }
app=DeskSnap.app/Contents
mkdir -p "$app/MacOS" "$app/Resources"
plutil -lint Info.plist
compile -O Sources/*.swift -o "$app/MacOS/DeskSnap"
cp Info.plist "$app/"
if [[ -f "$app/Resources/NOTICE" ]]; then rm "$app/Resources/NOTICE"; fi
cp LICENSE Assets/DeskSnap-Borderless.icns "$app/Resources/"
codesign --force --sign - --timestamp=none --options runtime DeskSnap.app
codesign --verify --strict DeskSnap.app
compile Sources/{DesktopHotKey,WindowSwitch}.swift Tests/Checks.swift -o "$CLANG_MODULE_CACHE_PATH/Checks"
"$CLANG_MODULE_CACHE_PATH/Checks"
