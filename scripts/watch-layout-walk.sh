#!/usr/bin/env bash
# Photographs every screen of the watch app on every simulator named, all of them at once, about a minute a screen list.
#
#   scripts/watch-layout-walk.sh <Debug simulator app> <out folder> <name=simulator id>… [-- <launch argument>…]
#
# Arguments after `--` go to every launch: `--shot-type-size accessibility3`, `--shot-dim`, `-AppleLanguages (ar)`.
# SCREENS="now-playing queue" narrows the walk; a new screen gets a line in `arguments_of`.
set -euo pipefail

APP=$1
OUT=$2
shift 2
WATCHES=()
while (($#)) && [[ $1 != -- ]]; do WATCHES+=("$1"); shift; done
(($#)) && shift
EXTRA=("$@")
BUNDLE=com.midgarcorp.flaccy.watchkitapp
ALL="continue shuffle library library-end empty receiving debut album album-tracks album-end artists genres genre playlists playlist discover discovered storage devices device devices-away now-playing now-playing-long queue"

arguments_of() {
    case $1 in
        continue) echo "" ;;
        shuffle) echo "--shot-shuffle" ;;
        library) echo "--shot-page-library" ;;
        library-end) echo "--shot-scroll end --shot-stage" ;;
        empty) echo "--shot-empty" ;;
        receiving) echo "--shot-receiving" ;;
        debut) echo "--shot-page-library -watch.debutShown NO" ;;
        album) echo "--shot-album Parallax" ;;
        album-tracks) echo "--shot-album Parallax --shot-scroll tracks:0.3" ;;
        album-end) echo "--shot-album Parallax --shot-scroll end" ;;
        artists) echo "--shot-artists" ;;
        genres) echo "--shot-genres" ;;
        genre) echo "--shot-genre" ;;
        playlists) echo "--sample-phone --shot-playlists" ;;
        playlist) echo "--sample-phone --shot-playlist" ;;
        discover) echo "--sample-phone --shot-discover" ;;
        discovered) echo "--sample-phone --shot-discovered" ;;
        storage) echo "--shot-storage" ;;
        devices) echo "--shot-devices" ;;
        device) echo "--shot-device" ;;
        devices-away) echo "--shot-devices --shot-devices-away" ;;
        now-playing) echo "--shot-play Machine --shot-seek 74" ;;
        now-playing-long) echo "--shot-play Cartography --shot-seek 74" ;;
        queue) echo "--shot-play Machine --shot-queue" ;;
        *) echo "unknown screen: $1" >&2; exit 2 ;;
    esac
}

launch() { xcrun simctl launch --terminate-running-process "$1" "$BUNDLE" "${@:2}" "${EXTRA[@]+"${EXTRA[@]}"}" > /dev/null; }

walk() {
    local name=${1%%=*} watch=${1#*=} screen flags
    xcrun simctl install "$watch" "$APP"
    mkdir -p "$OUT/$name"
    launch "$watch" -watch.debutShown YES
    sleep "${SEED:-6}"
    for screen in ${SCREENS:-$ALL}; do
        flags=$(arguments_of "$screen")
        [[ $screen == debut ]] || flags="-watch.debutShown YES $flags"
        # shellcheck disable=SC2086
        launch "$watch" $flags
        sleep "${REST:-5}"
        xcrun simctl io "$watch" screenshot --mask=black "$OUT/$name/$screen.png" > /dev/null 2>&1 || echo "no picture: $name $screen"
    done
    xcrun simctl terminate "$watch" "$BUNDLE" || true
}

for watch in "${WATCHES[@]}"; do walk "$watch" & done
wait
