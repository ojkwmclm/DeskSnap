#!/bin/bash
# Run one foreground suite at a time using previously compiled fixture drivers.
set -eu
cd "$(dirname "$0")/../.."
dir="${QA_DIR:-$PWD/.build/integration}"
run_suite() {
    if [[ -e "$dir/PAUSE" ]]; then echo "PAUSED before suite"; exit 0; fi
    local driver="$1"
    shift
    "$dir/$driver" "$@"
}
case "${1:-}" in
    excel)
        [[ $# == 2 && "$2" == /* && -d "$2" ]] || { echo "Expected absolute fixture directory" >&2; exit 2; }
        export FIXTURE_EXT=xlsx
        groups=(1,1 2,2 3,1 5,1 8,2 12,1 20,1)
        if [[ "${ALL_FIXTURES_OPEN:-}" == 1 ]]; then
            for group in "${groups[@]}"; do run_suite Excel "$2" "$group"; done
        else
            run_suite Excel "$2" "${groups[@]}"
        fi
        ;;
    appkit) run_suite Runner 5,3 3 ;;
    global) run_suite GlobalTrial 2 ;;
    *) echo "Choose excel /absolute/fixture/directory, appkit or global" >&2; exit 2 ;;
esac
