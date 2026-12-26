#!/usr/bin/env bash
# Presses every button of the watch app on every simulator named, all at once, from an earlier build-for-testing.
#
#   xcodebuild build-for-testing -project flaccy.xcodeproj -scheme flaccyWatchUITests \
#       -destination "generic/platform=watchOS Simulator" -derivedDataPath build/dd-watch CODE_SIGNING_ALLOWED=NO
#   scripts/watch-buttons.sh build/dd-watch <simulator id>[:<test>,<test>…]…
#
# Names after a colon run only those tests there, which spreads one round over several simulators.
set -uo pipefail

DERIVED=$1
shift
RUN=$(ls "$DERIVED"/Build/Products/flaccyWatchUITests_*.xctestrun | head -1)
LOGS=$DERIVED/button-logs
mkdir -p "$LOGS"

run() {
    local watch=${1%%:*} only=()
    if [[ $1 == *:* ]]; then
        for test in $(tr , ' ' <<< "${1#*:}"); do only+=("-only-testing:flaccyWatchUITests/WatchButtonsUITests/$test"); done
    fi
    xcodebuild test-without-building -xctestrun "$RUN" -destination "id=$watch" -parallel-testing-enabled NO \
        "${only[@]+"${only[@]}"}" > "$LOGS/$watch.log" 2>&1
    local status=$?
    grep -E "^Test Case .*(passed|failed)|error: -" "$LOGS/$watch.log" | cut -c1-260 | sed "s/^/${watch:0:4} /"
    return $status
}

pids=()
for watch in "$@"; do run "$watch" & pids+=($!); done
failed=0
for pid in "${pids[@]}"; do wait "$pid" || failed=1; done
((failed)) && echo "WATCH BUTTONS FAILED" || echo "WATCH BUTTONS PASSED"
exit $failed
