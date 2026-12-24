#!/usr/bin/env python3
"""Captures the seeded demo screens from a booted iPhone simulator, one launch per screen.

Every screen is one `FLACCY_ROUTE` (see `DemoRouter` in App/DemoMode.swift). The app
must already be installed on the simulator; this only launches, waits, and shoots.
A screen with `song_time` is shot when the playing song reaches that second, timed from the
app's "Demo: playing at <seconds>" log line, so a screen that moves with the song (the lyrics,
Behind the Song) lands on the same line in every language and on every device.

  capture_iphone.py --udid UDID --out DIR [--lang de] [--appearance dark|light] [--only a,b] [--discover URL]

Every launch poses the first day of a trial, the one on which nothing on screen speaks of it.

`--discover` points Discover and the day's album on Home at the invented world, served beside this by
`scripts/discover/serve.py --demo --today 2026-12-24 --port 8771` (`--day` when it is served as of another day).
"""
import argparse
import datetime
import os
import re
import shutil
import subprocess
import time

APP = "com.midgarcorp.flaccy"

SCREENS = {
    "home":         dict(env={"FLACCY_ROUTE": "home"}, wait=14),
    "discover":     dict(env={"FLACCY_ROUTE": "discover"}, wait=16),
    "discover-wide": dict(env={"FLACCY_ROUTE": "discover", "FLACCY_SIDEBAR": "0"}, wait=18, extra=["-playerColumn.hidden", "1"]),
    "discover-album": dict(env={"FLACCY_ROUTE": "discover-album"}, wait=18),
    "library":      dict(env={"FLACCY_ROUTE": "library"}, wait=14),
    "theme-liner-notes": dict(env={"FLACCY_ROUTE": "library", "FLACCY_THEME": "liner-notes"}, wait=14),
    "theme-hi-fi":  dict(env={"FLACCY_ROUTE": "library", "FLACCY_THEME": "hi-fi"}, wait=14),
    "theme-phosphor": dict(env={"FLACCY_ROUTE": "library", "FLACCY_THEME": "phosphor"}, wait=14),
    "songs":        dict(env={"FLACCY_ROUTE": "songs"}, wait=10),
    "artists":      dict(env={"FLACCY_ROUTE": "artists"}, wait=10),
    "playlists":    dict(env={"FLACCY_ROUTE": "playlists"}, wait=10),
    "album":        dict(env={"FLACCY_ROUTE": "album", "FLACCY_ALBUM": "Parallax Hours"}, wait=10),
    "artist":       dict(env={"FLACCY_ROUTE": "artist"}, wait=12),
    "now-playing":  dict(env={"FLACCY_ROUTE": "now-playing", "FLACCY_PLAYING": "1", "FLACCY_EQ": "1"}, wait=14),
    "equalizer":          dict(env={"FLACCY_ROUTE": "equalizer", "FLACCY_PLAYING": "1"}, wait=16),
    "equalizer-advanced": dict(env={"FLACCY_ROUTE": "equalizer-advanced", "FLACCY_PLAYING": "1"}, wait=16),
    "equalizer-presets":  dict(env={"FLACCY_ROUTE": "equalizer-presets", "FLACCY_PLAYING": "1"}, wait=16),
    "equalizer-outputs":  dict(env={"FLACCY_ROUTE": "equalizer-outputs", "FLACCY_PLAYING": "1"}, wait=16),
    "equalizer-import":   dict(env={"FLACCY_ROUTE": "equalizer-import", "FLACCY_PLAYING": "1"}, wait=16),
    "lyrics":       dict(env={"FLACCY_ROUTE": "lyrics", "FLACCY_PLAYING": "1"}, wait=18),
    "behind-the-song": dict(env={"FLACCY_ROUTE": "behind-the-song", "FLACCY_PLAYING": "1", "FLACCY_ELAPSED": "54"},
                            wait=60, song_time=60.5),
    "lyric-share":  dict(env={"FLACCY_ROUTE": "lyric-share", "FLACCY_PLAYING": "1"}, wait=24),
    "queue":        dict(env={"FLACCY_ROUTE": "queue"}, wait=12),
    "play-on":      dict(env={"FLACCY_ROUTE": "play-on"}, wait=14),
    "play-on-large": dict(env={"FLACCY_ROUTE": "play-on", "FLACCY_PLAY_ON_SHEET": "large"}, wait=16),
    "play-on-player": dict(env={"FLACCY_ROUTE": "play-on", "FLACCY_PLAY_ON_SHEET": "0"}, wait=14),
    "charts":       dict(env={"FLACCY_ROUTE": "charts", "FLACCY_PERIOD": "overall"}, wait=12),
    "year":         dict(env={"FLACCY_ROUTE": "year", "FLACCY_YEAR": "2026"}, wait=12),
    "settings":     dict(env={"FLACCY_ROUTE": "settings"}, wait=10),
    "listening":    dict(env={"FLACCY_ROUTE": "listening-guide"}, wait=10),
    "enrichment":   dict(env={"FLACCY_ROUTE": "enrichment"}, wait=10),
    "wantlist":     dict(env={"FLACCY_ROUTE": "wantlist"}, wait=10),
    "watch-sync":   dict(env={"FLACCY_ROUTE": "watch-sync"}, wait=12, extra=["--demo-watch-sync"]),
    "paywall":      dict(env={"FLACCY_ROUTE": "paywall"}, wait=10),
    "debut":        dict(env={"FLACCY_DEBUT": "1"}, wait=9, extra=["--debut"]),
}


def run(*args, env=None, check=True):
    return subprocess.run(args, env=env, check=check, capture_output=True, text=True)


def in_container(udid, *path):
    """A path in the app's own folder on the simulator."""
    container = run("xcrun", "simctl", "get_app_container", udid, APP, "data", check=False).stdout.strip()
    return os.path.join(container, *path)


def app_log(udid):
    """The app's own log on the simulator, or an empty string before the first launch."""
    try:
        with open(in_container(udid, "Library", "Logs", "flaccy.log"), errors="replace") as log:
            return log.read()
    except OSError:
        return ""


def invented_world(udid, address, lang, day):
    """What points the app at the invented world with its stories in `lang`, on the day it is served for. What the app
    kept of the same world in another language goes first."""
    shutil.rmtree(in_container(udid, "Library", "Caches", "Discover"), ignore_errors=True)
    return {"FLACCY_DISCOVER_URL": f"{address}/{lang}", "FLACCY_DISCOVER_COVERS": f"{address}/covers",
            "FLACCY_DISCOVER_APPLE": f"{address}/apple", "FLACCY_DISCOVER_DAY": day}


PLAYING = re.compile(r"^(\S+Z) .*Demo: playing at ([0-9.]+)", re.MULTILINE)


def wait_for_playing(udid, before, timeout):
    """The song's second and the wall-clock moment the app logged that playback started, read from the log written
    since `before` characters, or None once the timeout passes. The line's own timestamp is used because the file can
    take seconds to receive it on a busy Mac. A log shorter than before was rolled over, so all of it is new."""
    deadline = time.time() + timeout
    while time.time() < deadline:
        log = app_log(udid)
        found = PLAYING.search(log[before:] if len(log) >= before else log)
        if found:
            stamp = datetime.datetime.fromisoformat(found.group(1).replace("Z", "+00:00")).timestamp()
            return float(found.group(2)), stamp
        time.sleep(0.1)
    return None


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--udid", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--lang", default="en")
    parser.add_argument("--locale", default=None)
    parser.add_argument("--appearance", default="dark")
    parser.add_argument("--only", default="")
    parser.add_argument("--discover", default="")
    parser.add_argument("--day", default="2026-12-24")
    args = parser.parse_args()

    os.makedirs(args.out, exist_ok=True)
    run("xcrun", "simctl", "ui", args.udid, "appearance", args.appearance)
    names = [n for n in args.only.split(",") if n] or list(SCREENS)
    locale = args.locale or args.lang.replace("-", "_")
    world = invented_world(args.udid, args.discover, args.lang, args.day) if args.discover else {}

    for name in names:
        screen = SCREENS[name]
        env = dict(os.environ)
        for key, value in {**world, **screen["env"]}.items():
            env["SIMCTL_CHILD_" + key] = value
        launch = ["xcrun", "simctl", "launch", "--terminate-running-process", args.udid, APP,
                  "--seed-screenshots", "--trial-day", "1", "--store-picture", "-AppleLanguages", f"({args.lang})", "-AppleLocale", locale,
                  "-albumSort", "title", "-artistDetailAlbumSort", "title"] + screen.get("extra", [])
        logged = len(app_log(args.udid)) if "song_time" in screen else 0
        subprocess.run(launch, env=env, check=True, capture_output=True)
        if "song_time" in screen:
            playing = wait_for_playing(args.udid, logged, screen["wait"])
            if playing is None:
                raise SystemExit(f"{name}: the app never logged that it started playing")
            second, logged_at = playing
            time.sleep(max(screen["song_time"] - second - (time.time() - logged_at), 0))
        else:
            time.sleep(screen["wait"])
        target = os.path.join(args.out, f"{name}.png")
        run("xcrun", "simctl", "io", args.udid, "screenshot", target)
        print("shot", name, flush=True)


if __name__ == "__main__":
    main()
