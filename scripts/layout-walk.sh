#!/usr/bin/env bash
### Looks at every screen of the iPhone app in each of its languages for cut texts, squeezed icons and things that touch.
###
###     scripts/layout-walk.sh APP_PATH OUT SIMULATOR [LANGUAGE:REGION ...]
###
### APP_PATH is a Debug build for the simulator, SIMULATOR the UDID of a small iPhone (an iPhone SE), best one made for the
### walk, since the demo library replaces the one it holds. Without languages it takes all 22, up to ten minutes each.
### OUT gets what tools/layout/check_layout.py writes; the screens that need a launch of their own land in OUT/<launch>.
### LAYOUT_ARGS passes more of that tool's options on, such as "--text-size extra-extra-extra-large". Discover shows the
### invented world of scripts/discover/demo, which the walk serves to the simulator on this Mac's port DISCOVER_PORT (8779).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$HERE/../../../tools/layout/check_layout.py"
BUNDLE="com.midgarcorp.flaccy"
ROUTER='$s6flaccy8DemoWalkO19showRequestedScreenyyFZ'
PAUSE=3

NEWCOMER=(welcome server-setup computer-guide import-help import-help-formats import-help-zip import-help-space
  import-help-failed showcase showcase-everything add-server add-flaccy-server)
LIBRARY=(home home-edit library songs artists genres genre playlists smart-playlist smart-playlist-editor album artist
  playlist wantlist search add-songs duplicates artwork-editor track-info album-info make-playlist streaming)
DISCOVER=(discover discover-album discover-wall discover-filters discover-search discover-get-it home-today
  artist-lacking search-discover)
RECAP=(share-cards charts chart-share year)
SETTINGS=(settings settings-plan settings-appearance settings-notifications settings-sound settings-playback
  settings-library settings-servers settings-lastfm settings-about listening-guide themes recap-notifications enrichment
  watch-sync watch-help watch-help-pair song-volumes hidden-songs remove-local-music merge-summary server-detail server-move
  server-moving server-moved paywall)
PLAYER=(now-playing now-playing-background player-effects song-volume album-volume equalizer equalizer-advanced equalizer-presets equalizer-outputs
  equalizer-import equalizer-describe behind-the-song queue lyrics lyric-share play-on play-on-offer lyrics-untimed lyrics-sheet)
ALL_LANGUAGES=(ar:ar_SA da:da_DK de:de_DE en:en_US es:es_ES fi:fi_FI fr:fr_FR id:id_ID is:is_IS it:it_IT ja:ja_JP ko:ko_KR
  nb:nb_NO pl:pl_PL pt-BR:pt_BR ru:ru_RU sv:sv_SE th:th_TH tr:tr_TR vi:vi_VN zh-Hans:zh_CN zh-Hant:zh_TW)

if (($# < 3)); then
  sed -n 's/^### \{0,1\}//p' "${BASH_SOURCE[0]}" | head -12 >&2
  exit 64
fi
APP="$1" OUT="$2" SIMULATOR="$3"
shift 3
LANGUAGES=("$@")
((${#LANGUAGES[@]})) || LANGUAGES=("${ALL_LANGUAGES[@]}")

DISCOVER_AT="http://127.0.0.1:${DISCOVER_PORT:-8779}"
export SIMCTL_CHILD_FLACCY_DISCOVER_URL="$DISCOVER_AT"
export SIMCTL_CHILD_FLACCY_DISCOVER_COVERS="$DISCOVER_AT/covers"
export SIMCTL_CHILD_FLACCY_DISCOVER_APPLE="$DISCOVER_AT/apple"
python3 "$HERE/discover/serve.py" --demo --port "${DISCOVER_AT##*:}" >/dev/null 2>&1 &
trap 'kill %1 2>/dev/null' EXIT

### Joins the names of screens the way the tool takes them.
listed() {
  local IFS=,
  echo "$*"
}

### Walks the screens named after the folder for the findings and what the launch needs besides.
walk() {
  local out="$1" screens="$2"
  shift 2
  # shellcheck disable=SC2086
  "$CHECK" "$APP" "$out" --bundle "$BUNDLE" --on "$SIMULATOR" --variable FLACCY_ROUTE --pause "$PAUSE" \
    --with=--seed-screenshots --with=--posed-prices --screens "$screens" "$@" ${LAYOUT_ARGS:-} "${LANGUAGES[@]}"
}

### Starts the app once and gives the demo library time to be made, which the first launch on a simulator needs.
settle_library() {
  xcrun simctl bootstatus "$SIMULATOR" -b >/dev/null
  xcrun simctl install "$SIMULATOR" "$APP"
  SIMCTL_CHILD_FLACCY_ROUTE=home xcrun simctl launch --terminate-running-process "$SIMULATOR" "$BUNDLE" --seed-screenshots >/dev/null
  sleep "${LAYOUT_SETTLE:-45}"
}

status=0
settle_library
walk "$OUT" "$(listed "${NEWCOMER[@]}" "${LIBRARY[@]}" "${RECAP[@]}" "${SETTINGS[@]}" "${PLAYER[@]}")" --router "$ROUTER" || status=1
PAUSE=6 walk "$OUT/discover" "$(listed "${DISCOVER[@]}")" --router "$ROUTER" || status=1
walk "$OUT/trial" "$(listed home paywall settings-plan showcase)" --router "$ROUTER" --with=--trial-day --with=6 || status=1
walk "$OUT/welcome-back" "$(listed home paywall settings-plan showcase)" --router "$ROUTER" --with=--trial-day --with=9 || status=1
walk "$OUT/ended" "$(listed home paywall settings-plan)" --router "$ROUTER" --with=--trial-day --with=20 || status=1
walk "$OUT/second-look" "$(listed home paywall settings-plan)" --router "$ROUTER" --with=--trial-day --with=38 || status=1
walk "$OUT/empty" "$(listed home-empty library-empty)" || status=1
walk "$OUT/closed" "$(listed library-full library-closed)" || status=1
for view in wall carousel; do
  walk "$OUT/albums-$view" library --router "$ROUTER" --environment "FLACCY_ALBUMS_VIEW=$view" || status=1
done
for plan in new trial expired owned; do
  walk "$OUT/sidebar-$plan" home --pause 6 --environment MIDGAR_SIDEBAR=open --environment "FLACCY_SIDEBAR_PLAN=$plan" || status=1
done
exit "$status"
