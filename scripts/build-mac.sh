#!/usr/bin/env bash
# Sync the working tree to the Mac and compile the Apple clients there.
# The Linux box authors; the Mac (over Tailscale) owns the iOS/macOS/watchOS/tvOS SDKs.
# scripts/test-shared.sh gates the builds: a cross-language change that breaks
# the FlaccyCore/flaccy-shared parity proof must never reach a device build.
# The Mac keeps its own gitignored App/Secrets.swift and Core/*/Artifacts, so the
# sync must never delete them; everything else mirrors this tree exactly, uncommitted work included.
# After an iOS, macOS or tvOS build, scripts/check-strings.py names every compiled
# string the catalog lacks or has not translated — a report, never a failure.
#
#   scripts/build-mac.sh            # build iOS + macOS + watchOS + tvOS
#   scripts/build-mac.sh ios        # one platform only: ios | mac | watch | tv
set -euo pipefail

ONLY="${1:-all}"

RSYNC_EXCLUDES=(
    --exclude '.git'
    --exclude 'build'
    --exclude 'build-*'
    --exclude 'DerivedData'
    --exclude '.build'
    --exclude 'linux/target'
    --exclude 'App/Secrets.swift'
    --exclude 'Core/*/Artifacts'
)

if [[ "$(uname -n)" != "macbook" ]]; then
    APP_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    MONOREPO_ROOT="$(cd "$APP_ROOT/../.." && pwd)"
    rsync -az --delete "${RSYNC_EXCLUDES[@]}" "$APP_ROOT/" macbook:Dev/ios/flaccy/
    rsync -az --delete --mkpath "$MONOREPO_ROOT/build/xcodegen/" macbook:Dev/build/xcodegen/
    rsync -az --delete --mkpath "$MONOREPO_ROOT/packages/MidgarKit/" macbook:Dev/packages/MidgarKit/
fi

ssh macbook "ONLY=$(printf %q "$ONLY") bash -l" <<'REMOTE'
set -euo pipefail
cd ~/Dev/ios/flaccy

xcodegen generate --quiet

if ! scripts/test-shared.sh; then
    echo "** SHARED TESTS FAILED — NOT BUILDING **"
    exit 1
fi

build_one() {
    local scheme=$1 dest=$2 log=/tmp/flaccy-build-$3.log
    if ! xcodebuild -project flaccy.xcodeproj -scheme "$scheme" -destination "$dest" \
        -configuration Debug -derivedDataPath "build/dd-$3" \
        CODE_SIGNING_ALLOWED=NO build > "$log" 2>&1; then
        grep -E "error:" "$log" | sort -u | tail -30
        echo "** $scheme BUILD FAILED **"
        exit 1
    fi
    echo "** $scheme BUILD SUCCEEDED **"
}

case "$ONLY" in
    ios)   build_one flaccy "generic/platform=iOS Simulator" ios ;;
    mac)   build_one flaccyMac "platform=macOS" mac ;;
    watch) build_one "flaccyWatch Watch App" "generic/platform=watchOS Simulator" watch ;;
    tv)    build_one flaccyTV "generic/platform=tvOS Simulator" tv ;;
    all)
        build_one flaccy "generic/platform=iOS Simulator" ios
        build_one flaccyMac "platform=macOS" mac
        build_one "flaccyWatch Watch App" "generic/platform=watchOS Simulator" watch
        build_one flaccyTV "generic/platform=tvOS Simulator" tv
        ;;
    *) echo "unknown platform: $ONLY (use ios|mac|watch|tv)"; exit 2 ;;
esac

if [[ "$ONLY" != watch ]]; then
    python3 scripts/check-strings.py build/dd-ios build/dd-mac build/dd-tv || true
fi
REMOTE
