#!/usr/bin/env bash
# The Apple Watch store screens, taken on an Apple Watch Ultra 4 simulator (422x514) with the invented music. Run on the Mac.
#   capture_watch.sh UDID APP OUT folder[:language:region] ...     continue, nowplaying, library, album, receiving
# "no:nb:nb_NO" names the store folder, the language and the region; "fi" alone stands for "fi:fi:fi_FI". Several simulators
# share the languages when each gets its own. build_watch_set.py frames what this leaves in OUT/<folder>/.
set -euo pipefail

BUNDLE=com.midgarcorp.flaccy.watchkitapp
WATCH=$1
APP=$2
OUT=$3
shift 3

start() {
    xcrun simctl launch --terminate-running-process "$WATCH" "$BUNDLE" -watch.debutShown YES \
        -AppleLanguages "($LANGUAGE)" -AppleLocale "$REGION" "$@" > /dev/null
}

picture() {
    local name=$1
    shift
    start "$@"
    sleep "${REST:-5}"
    xcrun simctl io "$WATCH" screenshot --mask=black "$OUT/$FOLDER/$name.png" > /dev/null 2>&1
}

xcrun simctl install "$WATCH" "$APP"
for spec in "$@"; do
    IFS=: read -r FOLDER LANGUAGE REGION <<< "$spec"
    LANGUAGE="${LANGUAGE:-$FOLDER}"
    REGION="${REGION:-${LANGUAGE}_$(tr '[:lower:]' '[:upper:]' <<< "$LANGUAGE")}"
    mkdir -p "$OUT/$FOLDER"
    picture nowplaying --shot-shuffle --shot-play Machine --shot-seek 107
    picture continue
    picture library --shot-page-library
    picture album --shot-album Parallax
    picture receiving --shot-receiving
done
xcrun simctl terminate "$WATCH" "$BUNDLE" || true
