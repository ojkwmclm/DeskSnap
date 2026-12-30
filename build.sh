#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
root="$PWD/.build"
mkdir -p "$root"
[[ ! -L "$root" ]]
stage=$(mktemp -d "$root/stage.XXXXXXXX")
trap '[[ -d "$stage" && ! -L "$stage" ]] && rm -rf -- "$stage"' EXIT
export CLANG_MODULE_CACHE_PATH="${DESKSNAP_MODULE_CACHE:-$root/modules}"
compile() { xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -warnings-as-errors "$@"; }
plutil -lint Info.plist
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
build=$(plutil -extract CFBundleVersion raw Info.plist)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[0-9]+$ ]]
name="DeskSnap-$version-$build-$(uname -m)"
app="$stage/DeskSnap.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
compile -O Sources/*.swift -o "$app/MacOS/DeskSnap"
compile Sources/{DesktopHotKey,WindowSwitch}.swift Tests/Checks.swift -o "$stage/Checks"
"$stage/Checks"
if [[ ${LOCAL_WINDOWS:-0} == 1 ]]; then
    compile -D LOCAL_WINDOWS Sources/{AXWindows,WindowSwitch,WindowWatch}.swift Tests/LocalWindows.swift -o "$stage/LocalWindows"
    "$stage/LocalWindows"
fi
cp Info.plist "$app/"
cp LICENSE NOTICE THIRD-PARTY-NOTICES.txt Assets/DeskSnap-Borderless.icns "$app/Resources/"
test -s "$app/Resources/DeskSnap-Borderless.icns"
codesign --force --sign - --timestamp=none --options runtime "$stage/DeskSnap.app"
codesign --verify --strict "$stage/DeskSnap.app"
ditto -c -k --keepParent "$stage/DeskSnap.app" "$stage/$name.zip"
unzip -tq "$stage/$name.zip"
ditto -x -k "$stage/$name.zip" "$stage/check"
codesign --verify --strict "$stage/check/DeskSnap.app"
cmp Info.plist "$stage/check/DeskSnap.app/Contents/Info.plist"
for notice in LICENSE NOTICE THIRD-PARTY-NOTICES.txt; do
    cmp "$notice" "$stage/check/DeskSnap.app/Contents/Resources/$notice"
done
mkdir -p "$root/candidates"
target=$(mktemp -d "$root/candidates/$name.XXXXXXXX")
mv "$stage/DeskSnap.app" "$stage/$name.zip" "$target/"
(cd "$target" && shasum -a 256 "$name.zip" | tee SHA256SUMS)
echo "Local candidate: $target"
