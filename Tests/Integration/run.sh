#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
dir="${QA_DIR:-$PWD/.build/integration}"
mkdir -p "$dir"
compile() { xcrun swiftc -O -warnings-as-errors -module-cache-path "$dir/cache" "$@"; }
compile Tests/Integration/Group.swift -o "$dir/Group"
compile -D FIXTURE Sources/{AXWindows,WindowSwitch,WindowWatch}.swift Tests/Integration/Runner.swift -o "$dir/Runner"
"$dir/Runner" "${1:-5,3}" "${2:-3}"
