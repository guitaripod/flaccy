#!/usr/bin/env bash
### Launches the iPhone app with a library it cannot open and checks that it stays up, keeps the saved queue, and opens the
### library once it can (crash 0f0e5a32bc047d6c, Flaccy 2.3.1).
###
###     scripts/closed-library-launch.sh APP_PATH OUT SIMULATOR
###
### APP_PATH is a Debug build for the simulator, SIMULATOR the UDID of one made for this, since the app there is erased.
### Two libraries: one whose file the app may not read, as before the first unlock after a restart, and a new one on a
### full disk. OUT gets a picture of each, to be looked at, and the report of a crash. The disk is an image behind a link, so
### its page names SQLite's answer; FLACCY_ROUTE=library-full shows the one for a device without space.
set -euo pipefail

if (($# != 3)); then
  sed -n 's/^### \{0,1\}//p' "${BASH_SOURCE[0]}" >&2
  exit 64
fi
APP="$1" OUT="$2" SIMULATOR="$3"
BUNDLE="com.midgarcorp.flaccy"
REPORTS="$HOME/Library/Logs/DiagnosticReports"
WORK="$(mktemp -d)"
QUEUED="Album/01 Planted by the check.flac"
LIBRARY=""
status=0
mkdir -p "$OUT"
touch "$WORK/began"

### Gives back what the checks took away, whatever happened.
tidy() {
  xcrun simctl terminate "$SIMULATOR" "$BUNDLE" >/dev/null 2>&1 || true
  [[ -n "$LIBRARY" && ! -L "$LIBRARY" && -e "$LIBRARY/library.sqlite" ]] && chmod 644 "$LIBRARY/library.sqlite"
  if [[ -d "$WORK/disk" ]]; then hdiutil detach -quiet -force "$WORK/disk" || true; fi
  rm -rf "$WORK"
}
trap tidy EXIT

### Starts the app and prints its process id.
start() {
  xcrun simctl launch --terminate-running-process "$SIMULATOR" "$BUNDLE" | awk '{ print $NF }'
}

### Copies the newest report of a crash since the check began, which the Mac writes a few seconds after it.
keep_report() {
  local report
  for _ in {1..15}; do
    report="$(find "$REPORTS" -name 'flaccy-*.ips' -newer "$WORK/began" | tail -1)"
    if [[ -n "$report" ]]; then
      cp "$report" "$1"
      touch "$WORK/began"
      return
    fi
    sleep 1
  done
}

### Writes a queue of one song into the app's settings, as an earlier launch would have saved it.
plant_queue() {
  xcrun simctl spawn "$SIMULATOR" defaults write "$SETTINGS" flaccy.queue.paths -array "$QUEUED"
}

### Leaves the app with its library still closed, which is when the player saves its queue, and checks the planted one.
keeps_the_queue() {
  xcrun simctl launch "$SIMULATOR" com.apple.Preferences >/dev/null
  sleep 3
  if xcrun simctl spawn "$SIMULATOR" defaults read "$SETTINGS" flaccy.queue.paths | grep -qF "$QUEUED"; then
    echo "passed  $1: the saved queue is kept"
  else
    echo "FAILED  $1: the saved queue is gone"
    return 1
  fi
}

### Whether the app is still up a few seconds after it started, with a picture of what it shows.
stays_up() {
  local name="$1" pid="$2"
  sleep 5
  if ! kill -0 "$pid" 2>/dev/null; then
    keep_report "$OUT/$name.ips"
    echo "FAILED  $name: the app stopped"
    return 1
  fi
  xcrun simctl io "$SIMULATOR" screenshot "$OUT/$name.png" >/dev/null 2>&1
  echo "passed  $name: the app stays up"
}

### How often the log says that a library was opened.
openings() {
  grep -c 'Database initialized' "$LOG" || true
}

### Comes back to the app, which tries the library again, and checks that the log says it opened.
opens_on_return() {
  local name="$1" before
  before="$(openings)"
  xcrun simctl launch "$SIMULATOR" "$BUNDLE" >/dev/null
  sleep 5
  xcrun simctl io "$SIMULATOR" screenshot "$OUT/$name-opened.png" >/dev/null 2>&1
  if (($(openings) > before)); then
    echo "passed  $name: the library opens on return"
  else
    echo "FAILED  $name: the library stays closed"
    return 1
  fi
}

xcrun simctl bootstatus "$SIMULATOR" -b >/dev/null
xcrun simctl uninstall "$SIMULATOR" "$BUNDLE" >/dev/null 2>&1 || true
xcrun simctl install "$SIMULATOR" "$APP"
start >/dev/null
sleep 5
xcrun simctl terminate "$SIMULATOR" "$BUNDLE"
DATA="$(xcrun simctl get_app_container "$SIMULATOR" "$BUNDLE" data)"
LIBRARY="$DATA/Library/Application Support/flaccy"
LOG="$DATA/Library/Logs/flaccy.log"
SETTINGS="$DATA/Library/Preferences/$BUNDLE"

plant_queue
chmod 000 "$LIBRARY/library.sqlite"
if stays_up refused "$(start)"; then
  keeps_the_queue refused || status=1
  chmod 644 "$LIBRARY/library.sqlite"
  opens_on_return refused || status=1
else
  status=1
  chmod 644 "$LIBRARY/library.sqlite"
fi
xcrun simctl terminate "$SIMULATOR" "$BUNDLE" >/dev/null 2>&1 || true

mkdir "$WORK/disk"
hdiutil create -quiet -size 20m -fs APFS -volname flaccyfull "$WORK/full.dmg"
hdiutil attach -quiet -nobrowse -mountpoint "$WORK/disk" "$WORK/full.dmg"
mkdir "$WORK/disk/flaccy"
dd if=/dev/zero of="$WORK/disk/filler" bs=64k 2>/dev/null || true
dd if=/dev/zero of="$WORK/disk/filler-end" bs=512 2>/dev/null || true
mv "$LIBRARY" "$WORK/library"
ln -s "$WORK/disk/flaccy" "$LIBRARY"
plant_queue
if stays_up full "$(start)"; then
  keeps_the_queue full || status=1
  rm "$WORK/disk/filler" "$WORK/disk/filler-end"
  opens_on_return full || status=1
else
  status=1
fi
xcrun simctl terminate "$SIMULATOR" "$BUNDLE" >/dev/null 2>&1 || true
rm "$LIBRARY"
mv "$WORK/library" "$LIBRARY"
exit "$status"
