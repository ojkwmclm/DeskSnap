#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
dir="$tmp/DeskSnap.iconset"
mkdir "$dir"
CLANG_MODULE_CACHE_PATH="$tmp/cache" xcrun swift Tools/Borderless.swift "$dir"
cp "$dir/icon_512x512@2x.png" Assets/DeskSnap-Borderless.png
cp "$dir/icon_256x256.png" Assets/Borderless-Preview.png
iconutil -c icns "$dir" -o Assets/DeskSnap-Borderless.icns
