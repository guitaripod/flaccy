#!/usr/bin/env bash
# The Apple TV store pictures (3840x2160), taken in the simulator over a throwaway Flaccy Server with the invented music of
# tv_library.py. Run on the Mac. The server announces itself on this network and lets whoever asks in after ten seconds.
#   capture_tv.sh pages HOME_UDID OUT locale[:language:region] ...     home, albums, album, lyrics, queue; HOME_UDID is connected
#                                                             and the song with the lyrics is the one its Home goes on with
#   capture_tv.sh lyrics HOME_UDID OUT locale[:language:region] ...    the lyrics alone
#   capture_tv.sh join NEW_UDID APP OUT locale[:language:region] ...   the digits and the arrival; NEW_UDID is set up afresh each time
set -euo pipefail

APP_ID=com.midgarcorp.flaccy
SIM=""

### Presses the remote: r l d u move, s select, b back, p play/pause; a number waits that many seconds.
press() {
    local key code
    for key in "$@"; do
        case "$key" in
            r) code=79 ;; l) code=80 ;; d) code=81 ;; u) code=82 ;; s) code=40 ;; b) code=41 ;; p) code=44 ;;
            *) sleep "$key"; continue ;;
        esac
        axe key "$code" --udid "$SIM" > /dev/null
        sleep 0.7
    done
}

picture() {
    xcrun simctl io "$SIM" screenshot --type=png "$1.png" > /dev/null 2>&1
    sips -s format jpeg -s formatOptions 88 "$1.png" --out "$1.jpg" > /dev/null
    rm "$1.png"
}

start() {
    xcrun simctl terminate "$SIM" "$APP_ID" 2> /dev/null || true
    xcrun simctl launch "$SIM" "$APP_ID" -AppleLanguages "($1)" -AppleLocale "$2" -flaccy.tv.playerShowsLyrics YES > /dev/null
}

### Splits "no:nb:nb_NO" into its three parts; "fi" alone stands for "fi:fi:fi_FI".
spell() {
    IFS=: read -r FOLDER LANGUAGE REGION <<< "$1"
    LANGUAGE="${LANGUAGE:-$FOLDER}"
    REGION="${REGION:-${LANGUAGE}_$(tr '[:lower:]' '[:upper:]' <<< "$LANGUAGE")}"
}

### Starts the song that leads Home over and pauses it with its lyrics under way.
pose() {
    start en en_US
    press 8 s 2 l s 1
    sleep 16
    press p 1
    xcrun simctl launch "$SIM" com.apple.TVSettings > /dev/null
    sleep 3
}

### Photographs the player with its lyrics once it rests and its controls have gone.
resting_player() {
    start "$LANGUAGE" "$REGION"
    press 8 s
    sleep 18
    picture "$1/02-lyrics"
}

### The lyrics alone, for when nothing else on the other screens has changed.
lyrics() {
    SIM="$1"
    local out="$2" locale
    shift 2
    for locale in "$@"; do
        spell "$locale"
        mkdir -p "$out/$FOLDER"
        pose
        resting_player "$out/$FOLDER"
        echo "$FOLDER"
    done
    xcrun simctl terminate "$SIM" "$APP_ID" || true
}

pages() {
    SIM="$1"
    local out="$2" locale folder
    shift 2
    for locale in "$@"; do
        spell "$locale"
        folder="$out/$FOLDER"
        mkdir -p "$folder"
        pose
        start "$LANGUAGE" "$REGION"
        press 8
        picture "$folder/03-home"
        press u u r 2 d 2
        picture "$folder/04-albums"
        press s 3
        picture "$folder/06-album"
        resting_player "$folder"
        press b 1 b 2 r r s 3 d l l l r r s
        sleep 11
        picture "$folder/07-queue"
        echo "$FOLDER"
    done
    xcrun simctl terminate "$SIM" "$APP_ID" || true
}

join() {
    SIM="$1"
    local app="$2" out="$3" locale folder
    shift 3
    for locale in "$@"; do
        spell "$locale"
        folder="$out/$FOLDER"
        mkdir -p "$folder"
        xcrun simctl terminate "$SIM" "$APP_ID" 2> /dev/null || true
        xcrun simctl uninstall "$SIM" "$APP_ID"
        xcrun simctl keychain "$SIM" reset
        xcrun simctl install "$SIM" "$app"
        start "$LANGUAGE" "$REGION"
        press 6 s 5 u s 8
        picture "$folder/05-allow"
        sleep 15
        picture "$folder/01-arrival"
        echo "$FOLDER"
    done
}

"$@"
