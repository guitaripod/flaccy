#!/usr/bin/env bash
set -euo pipefail

readonly MUSIC="$1"
readonly SECONDS_LONG=20

### One song of quiet noise: its file below the music folder, then its tags as ffmpeg takes them.
song() {
    local file="$MUSIC/$1"
    shift
    local tags=()
    for tag in "$@"; do
        tags+=(-metadata "$tag")
    done
    mkdir -p "$(dirname "$file")"
    ffmpeg -v error -y -f lavfi -i "anoisesrc=duration=$SECONDS_LONG:color=brown:sample_rate=44100:amplitude=0.4:seed=$((++SEED))" \
        -ac 2 "${tags[@]}" "$file" </dev/null
}

### A song of the album whose names hold an umlaut, an ampersand and a sharp s.
first_ride() {
    song "Ada & Jörg Ensemble/Erste Fahrt (2024)/0$1 $2.flac" title="$2" artist="Ada & Jörg Ensemble" \
        album_artist="Ada & Jörg Ensemble" album="Erste Fahrt" track="$1" date=2024 genre=Jazz
}

### A song of the album that comes in two lossy formats.
blue_hours() {
    song "Marta Lind/Blue Hours/0$1 $2.$3" title="$2" artist="Marta Lind" album_artist="Marta Lind" \
        album="Blue Hours" track="$1" date=2023
}

SEED=0
first_ride 1 "Yö & päivä"
first_ride 2 "Regen"
first_ride 3 "Über den Fluß"
blue_hours 1 "Slow Lantern" mp3
blue_hours 2 "Harbour" opus
song '$RECYCLE.BIN/S-1-5-21/$RABC123.flac' title="Deleted long ago" artist=Nobody album=Gone
