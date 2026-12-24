#!/usr/bin/env python3
"""Drives the seeded Debug build on an iPhone Duo simulator and shoots the raws `build_duo_set.py` composes, named
<screen>__<state>.png, each at the size of its App Store slot. The app must already be installed and launched once
(the simulator turns only with an app in front).

  capture_duo.py --udid UDID --out DIR --discover URL [--lang de] [--locale de_DE] [--only home-playing,lyrics] [--again]

`--discover` points Discover and the day's album on Home at the invented world, served beside this by
`scripts/discover/serve.py --demo --today 2026-12-24 --port 8771` (`--day` when it is served as of another day).
What is there already is left alone unless `--again` is given. The half open poses come from the app itself
(`FLACCY_FOLD`), since no simulator bends its hinge. A screen with `song_time` is shot when the song reaches that second,
as in `capture_iphone.py`, so the lyrics stand on the same line in every language.
"""
import argparse
import os
import subprocess
import time

from capture_iphone import APP, app_log, invented_world, run, wait_for_playing

STATES = {
    "inner-landscape": dict(display="open", turn="landscape", env={}),
    "book-landscape": dict(display="open", turn="landscape", env={"FLACCY_FOLD": "book"}),
    "inner-portrait": dict(display="open", turn="portrait", env={}),
    "laptop-portrait": dict(display="open", turn="portrait", env={"FLACCY_FOLD": "laptop"}),
    "outer-portrait": dict(display="close", turn="portrait", env={}),
    "outer-landscape": dict(display="close", turn="landscape-flipped", env={}),
}

SCREENS = {
    "home-playing": dict(env={"FLACCY_ROUTE": "home-playing"}, wait=15),
    "discover-nq": dict(env={"FLACCY_ROUTE": "discover", "FLACCY_NO_QUEUE": "1"}, wait=16),
    "discover-album-nq": dict(env={"FLACCY_ROUTE": "discover-album", "FLACCY_NO_QUEUE": "1"}, wait=16),
    "now-playing": dict(env={"FLACCY_ROUTE": "now-playing", "FLACCY_PLAYING": "1", "FLACCY_EQ": "1"}, wait=60, song_time=53),
    "lyrics": dict(env={"FLACCY_ROUTE": "lyrics", "FLACCY_PLAYING": "1", "FLACCY_EQ": "1"}, wait=60, song_time=53),
    "charts": dict(env={"FLACCY_ROUTE": "charts", "FLACCY_PERIOD": "overall"}, wait=14),
    "library": dict(env={"FLACCY_ROUTE": "library"}, wait=14),
}

SHOTS = [
    ("home-playing", "inner-landscape"), ("discover-nq", "inner-landscape"), ("discover-album-nq", "inner-landscape"),
    ("now-playing", "inner-landscape"), ("lyrics", "book-landscape"), ("charts", "inner-portrait"),
    ("now-playing", "laptop-portrait"), ("now-playing", "outer-portrait"), ("library", "outer-portrait"),
    ("now-playing", "outer-landscape"),
]


def wait_for(udid, screen, logged):
    """Waits until the screen is ready: a fixed time, or until the song has reached its second. `logged` is how long the
    app's log was before the launch."""
    if "song_time" not in screen:
        return time.sleep(screen["wait"])
    playing = wait_for_playing(udid, logged, screen["wait"])
    if playing is None:
        raise SystemExit("the app never logged that it started playing")
    second, logged_at = playing
    time.sleep(max(screen["song_time"] - second - (time.time() - logged_at), 0))


def pose(udid, state):
    """Opens or closes the phone and turns it. A busy Mac refuses a turn now and then, so it is asked for again."""
    for command in (["duoctl", "-d", udid, state["display"]], ["duoctl", "-d", udid, "rotate", state["turn"]]):
        for tries_left in range(4, -1, -1):
            try:
                run(*command)
                break
            except subprocess.CalledProcessError:
                if not tries_left:
                    raise
                time.sleep(3)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--udid", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--discover", required=True)
    parser.add_argument("--lang", default="en")
    parser.add_argument("--locale", default=None)
    parser.add_argument("--day", default="2026-12-24")
    parser.add_argument("--only", default="")
    parser.add_argument("--again", action="store_true")
    args = parser.parse_args()

    os.makedirs(args.out, exist_ok=True)
    only = {name for name in args.only.split(",") if name}
    wanted = [(screen, state) for screen, state in SHOTS if not only or screen in only]
    target = {shot: os.path.join(args.out, "__".join(shot) + ".png") for shot in wanted}
    wanted = [shot for shot in wanted if args.again or not os.path.exists(target[shot])]
    if not wanted:
        return
    run("xcrun", "simctl", "ui", args.udid, "appearance", "dark")
    run("xcrun", "simctl", "status_bar", args.udid, "override", "--time", "9:41", "--batteryState", "charged", "--batteryLevel", "100",
        "--cellularBars", "4", "--wifiBars", "3")
    world = invented_world(args.udid, args.discover, args.lang, args.day)
    posed = None
    for shot in wanted:
        screen, state = SCREENS[shot[0]], STATES[shot[1]]
        if (state["display"], state["turn"]) != posed:
            pose(args.udid, state)
            posed = (state["display"], state["turn"])
        env = dict(os.environ)
        for key, value in {**world, **screen["env"], **state["env"]}.items():
            env["SIMCTL_CHILD_" + key] = value
        logged = len(app_log(args.udid))
        subprocess.run(["xcrun", "simctl", "launch", "--terminate-running-process", args.udid, APP, "--seed-screenshots", "--trial-day", "1",
                        "--store-picture", "-AppleLanguages", f"({args.lang})", "-AppleLocale", args.locale or args.lang.replace("-", "_"),
                        "-albumSort", "title"], env=env, check=True, capture_output=True)
        wait_for(args.udid, screen, logged)
        run("duoctl", "-d", args.udid, "screenshot", target[shot])
        print("shot", *shot, flush=True)


if __name__ == "__main__":
    main()
