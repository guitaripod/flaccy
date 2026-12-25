#!/usr/bin/env bash
# A throwaway flaccy-server for App Review: a generated demo library (no real music), a demo login, and a public HTTPS
# address through Tailscale Funnel. Every device that asks to join it is let in at once, since a reviewer's Apple TV has
# nobody to press Allow. Run it only while a version is in review; it comes back by itself after a restart until `stop`.
#   FLACCY_REVIEW_PASSWORD=<demo password> scripts/review-server.sh start
#   scripts/review-server.sh status
#   scripts/review-server.sh stop
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STATE="${XDG_CACHE_HOME:-$HOME/.cache}/flaccy-review-server"
UNITS="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
SERVICE=flaccy-review-server
DOORMAN=flaccy-review-doorman
PORT=4546

### The server program, copied beside the demo library so that an update of the installed one never changes what App Review sees.
install_server() {
    local installed
    installed=$(command -v flaccy-server) || { echo "install flaccy-server first (yay -S flaccy-server-bin)" >&2; exit 1; }
    install -Dm755 "$installed" "$STATE/bin/flaccy-server"
}

write_config() {
    cat > "$STATE/config.toml" <<TOML
music_folder = "$STATE/music"
address = "127.0.0.1"
port = $PORT
data_dir = "$STATE/data"
behind_proxy = true
TOML
}

### Allows whoever asks, every two seconds.
write_doorman() {
    cat > "$STATE/bin/doorman" <<'SH'
#!/usr/bin/env bash
set -uo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
ask() { "$here/bin/flaccy-server" --config "$here/config.toml" device "$@"; }
while sleep 2; do
    ask waiting | grep -oE '^[0-9]{4}\b' | while read -r code; do ask allow "$code"; done
done
SH
    chmod 755 "$STATE/bin/doorman"
}

write_unit() {
    local name="$1" title="$2" command="$3"
    mkdir -p "$UNITS"
    cat > "$UNITS/$name.service" <<UNIT
[Unit]
Description=$title
StartLimitIntervalSec=0

[Service]
ExecStart=$command
Restart=always
RestartSec=5

[Install]
WantedBy=default.target
UNIT
}

start() {
    : "${FLACCY_REVIEW_PASSWORD:?set FLACCY_REVIEW_PASSWORD to the demo password for the review notes}"
    mkdir -p "$STATE/data"
    install_server
    [[ -d "$STATE/music" ]] || bash "$HERE/linux/demo-seed.sh" "$STATE/music"
    write_config
    printf '%s\n' "$FLACCY_REVIEW_PASSWORD" | "$STATE/bin/flaccy-server" --config "$STATE/config.toml" password set --stdin
    "$STATE/bin/flaccy-server" --config "$STATE/config.toml" scan
    write_doorman
    write_unit "$SERVICE" "Flaccy: the demo server App Review connects to" "$STATE/bin/flaccy-server --config $STATE/config.toml serve"
    write_unit "$DOORMAN" "Flaccy: lets App Review's devices into the demo server" "$STATE/bin/doorman"
    systemctl --user daemon-reload
    systemctl --user enable --quiet "$SERVICE" "$DOORMAN"
    systemctl --user restart "$SERVICE" "$DOORMAN"
    tailscale funnel --bg "$PORT"
    status
    echo "Review notes: the address above, user name flaccy, the demo password you set. A device that asks to join is let in at once."
}

status() {
    systemctl --user --no-pager --lines=0 status "$SERVICE" "$DOORMAN" | grep -E '●|Active' || true
    tailscale funnel status
}

stop() {
    tailscale funnel --https=443 off || true
    systemctl --user disable --now "$SERVICE" "$DOORMAN" || true
    rm -f "$UNITS/$SERVICE.service" "$UNITS/$DOORMAN.service"
    systemctl --user daemon-reload
    echo "Review server stopped and unpublished."
}

case "${1:-}" in
    start | status | stop) "$1" ;;
    *)
        echo "usage: $0 start|status|stop" >&2
        exit 2
        ;;
esac
