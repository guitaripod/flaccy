#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REMOTE="${FLACCY_BUILD_HOST:-marcus@arch}"
REMOTE_DIR="Dev/flaccy-linux"
OUT_DIR="/tmp/flaccy-release"
PKG="flaccy-linux-x86_64"
TARBALL="$PKG.tar.gz"

### Whether this machine is the one that builds, so nothing has to go through ssh.
builds_here() {
  [[ "${REMOTE#*@}" == "$(uname -n)" ]]
}

### Runs the script on stdin on the build machine, with the Last.fm key it compiles in.
on_build_host() {
  if builds_here; then
    FLACCY_LASTFM_KEY="$FLACCY_LASTFM_KEY" bash -s
  else
    ssh "$REMOTE" "FLACCY_LASTFM_KEY='$FLACCY_LASTFM_KEY' bash -s"
  fi
}

### A path on the build machine, counted from its home folder, as rsync takes it.
at_build_host() {
  if builds_here; then (cd "$HOME" && realpath -m "$1"); else echo "$REMOTE:$1"; fi
}

### Stops before a release goes out with Git LFS placeholders in place of its pictures, as a new worktree holds them.
refuse_placeholder_pictures() {
  local placeholders
  placeholders="$(grep -rlaE '^version https://git-lfs' "$HERE/data" || true)"
  [[ -z "$placeholders" ]] && return
  echo "error: these pictures are Git LFS placeholders; run 'git lfs pull' in this checkout first:" >&2
  echo "$placeholders" >&2
  exit 1
}

refuse_placeholder_pictures

KEYS_FILE="${FLACCY_KEYS_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/flaccy/build-keys.env}"
if [[ -z "${FLACCY_LASTFM_KEY:-}" ]] && [[ -f "$KEYS_FILE" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "$KEYS_FILE"
  set +a
fi

value="${FLACCY_LASTFM_KEY:-}"
# A placeholder builds a release that shows the scrobbling UI and then fails
# every call at Last.fm — refuse to ship one.
if [[ ! "$value" =~ ^[0-9a-fA-F]{32}$ ]] || [[ -z "${value//${value:0:1}/}" ]]; then
  echo "error: FLACCY_LASTFM_KEY must be a real 32-character hex credential (set it, or put it in $KEYS_FILE)" >&2
  exit 1
fi

echo "Syncing sources to $REMOTE:$REMOTE_DIR..."
rsync -a --delete --exclude target \
  "$HERE/Cargo.toml" "$HERE/Cargo.lock" "$HERE/src" "$HERE/shared" "$HERE/library" "$HERE/discover" "$HERE/server" \
  "$HERE/server-core" "$HERE/server-core-ffi" "$HERE/server-embed-ffi" "$HERE/soak" "$HERE/data" \
  "$HERE/install.sh" "$HERE/README.md" "$HERE/RELEASE_NOTES.md" "$HERE/LICENSE" \
  "$(at_build_host "$REMOTE_DIR")/"

echo "Building release on $REMOTE..."
on_build_host <<'REMOTE_BUILD'
set -euo pipefail
cd ~/Dev/flaccy-linux
cargo build --release
rm -rf /tmp/flaccy-pkg
mkdir -p /tmp/flaccy-pkg/flaccy-linux-x86_64
cp target/release/flaccy install.sh README.md LICENSE /tmp/flaccy-pkg/flaccy-linux-x86_64/
cp -r data /tmp/flaccy-pkg/flaccy-linux-x86_64/
chmod 755 /tmp/flaccy-pkg/flaccy-linux-x86_64/flaccy /tmp/flaccy-pkg/flaccy-linux-x86_64/install.sh
cd /tmp/flaccy-pkg
tar -czf flaccy-linux-x86_64.tar.gz flaccy-linux-x86_64
sha256sum flaccy-linux-x86_64.tar.gz > flaccy-linux-x86_64.tar.gz.sha256
sha256sum flaccy-linux-x86_64.tar.gz
REMOTE_BUILD

mkdir -p "$OUT_DIR"
rsync -a "$(at_build_host "/tmp/flaccy-pkg/$TARBALL")" "$(at_build_host "/tmp/flaccy-pkg/$TARBALL.sha256")" "$OUT_DIR/"
echo "Artifacts in $OUT_DIR:"
ls -l "$OUT_DIR"
cat "$OUT_DIR/$TARBALL.sha256"
