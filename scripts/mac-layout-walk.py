#!/opt/homebrew/bin/python3
"""Looks at every screen of the Mac app for cut texts, lost padding and whatever a small window pushes out of sight.

    scripts/mac-layout-walk.py APP_PATH OUT [--size 960x620] [--display 1] [--queue] [--light] [--screens home,album] [LANGUAGE:REGION ...]

APP_PATH is a Debug build of Flaccy.app. It starts once for each screen, on the demo library under a throwaway home and
with empty settings, with tools/layout/mac_layout_check.m in its process, photographs its own window and is closed
again: about ten seconds a screen, and as many minutes a language. The smallest window (960x600) and one beside the open
queue (--queue) are where texts break first, --light shows what was only ever drawn for the dark, and a window of 1500x900
or more what has too much room. Without --screens it takes all of them, without languages the 22 the app speaks.

OUT gets a folder of pictures and LANGUAGE.json with the findings for each language, and sheets/ with four captioned
windows on a page. The findings are printed by place, over all languages, and the exit code is 1 when there are any.

The app leaves its pictures in a folder of the walk's own (FLACCY_SHOTS), apart from those of any other Flaccy somebody is
photographing on the Mac. Only one walk runs at a time all the same, since they share one domain of settings. The app comes
to the front for each picture, so nobody can work on the Mac meanwhile. Discover shows the invented world of
scripts/discover/demo, which the walk serves to the app itself.
"""
import argparse
import contextlib
import fcntl
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import time

HERE = pathlib.Path(__file__).resolve().parent
LAYOUT = HERE.parents[2] / "tools" / "layout"
sys.path.insert(0, str(LAYOUT))
from check_layout import sheets, summary, unanswered  # noqa: E402

PATIENCE = 90
QUIET = 3
STEP = 0.5
OPEN_QUEUE = "flaccy.mac.toggleQueue"
DISCOVER_PORT = "8779"
DISCOVER_AT = f"http://127.0.0.1:{DISCOVER_PORT}"
DISCOVER = {"FLACCY_DISCOVER_URL": DISCOVER_AT, "FLACCY_DISCOVER_COVERS": f"{DISCOVER_AT}/covers", "FLACCY_DISCOVER_APPLE": f"{DISCOVER_AT}/apple"}
SETTINGS = "flaccy.layout-walk"
LANGUAGES = ("ar:ar_SA da:da_DK de:de_DE en:en_US es:es_ES fi:fi_FI fr:fr_FR id:id_ID is:is_IS it:it_IT ja:ja_JP ko:ko_KR "
             "nb:nb_NO pl:pl_PL pt-BR:pt_BR ru:ru_RU sv:sv_SE th:th_TH tr:tr_TR vi:vi_VN zh-Hans:zh_CN zh-Hant:zh_TW").split()
MIRRORED = {"ar": ["-AppleTextDirection", "YES", "-NSForceRightToLeftWritingDirection", "YES"]}
LIGHT = ["-NSRequiresAquaSystemAppearance", "YES"]
DEMO = ["--hide-onboarding", "--seed-screenshots", "--posed-prices"]

PANELS = ("add-server remove-local-music hidden-songs usage-counts merge-summary server-detail server-move server-moving server-moved "
          "add-device timing-note equalizer-import equalizer-imported equalizer-quick").split()
SCREENS = {
    "home": ["--shot-home", "wide"],
    "home-low": ["--shot-home", "wide", "--home-scroll", "420"],
    "home-end": ["--shot-home", "wide", "--home-scroll", "2000"],
    "home-edit": ["--shot-home", "customize"],
    "home-dayone": ["--shot-home", "dayone", "--no-history"],
    "home-trial": ["--shot-home", "wide", "--trial-day", "3"],
    "home-back": ["--shot-home", "wide", "--trial-day", "9"],
    "home-ended": ["--shot-home", "wide", "--trial-day", "20"],
    "home-second": ["--shot-home", "wide", "--trial-day", "38"],
    "albums": ["--shot-section", "albums"],
    "songs": ["--shot-section", "songs"],
    "artists": ["--shot-section", "artists"],
    "genres": ["--shot-section", "genres"],
    "playlists": ["--shot-section", "playlists"],
    "home-today": ["--shot-discover", "home"],
    "discover": ["--shot-discover", "page"],
    "discover-low": ["--shot-discover", "page@0.4"],
    "discover-end": ["--shot-discover", "page@1"],
    "discover-album": ["--shot-discover", "album"],
    "discover-album-end": ["--shot-discover", "album@1"],
    "discover-wall": ["--shot-discover", "wall:everything"],
    "discover-filters": ["--shot-discover", "filters:everything"],
    "discover-search": ["--shot-discover", "search:night"],
    "discover-get-it": ["--shot-discover", "get"],
    "discover-owned": ["--shot-discover", "own:Lowlight Atlas;album:Lowlight Atlas"],
    "search-discover": ["--shot-discover", "find-discover:night"],
    "artist-lacking": ["--shot-discover", "artist:Meridian Wolde"],
    "wantlist": ["--shot-section", "wantlist"],
    "wantlist-end": ["--shot-section", "wantlist", "--scroll-bottom"],
    "charts": ["--shot-stats", "7day", "--seed-recent-scrobbles"],
    "charts-end": ["--shot-stats", "7day", "--seed-recent-scrobbles", "--scroll-bottom"],
    "charts-empty": ["--shot-section", "charts", "--no-history"],
    "year": ["--shot-section", "yearinmusic"],
    "guide": ["--shot-section", "guide"],
    "album": ["--shot-album", "Parallax Hours"],
    "artist": ["--shot-artist", "Meridian Wolde"],
    "genre": ["--shot-genre", "Folk"],
    "playlist": ["--shot-playlist", "Late Shift"],
    "smart": ["--shot-smart-playlist", "page"],
    "smart-editor": ["--shot-smart-playlist", "editor"],
    "now-playing": ["--shot-nowplaying"],
    "now-playing-artwork": ["--shot-nowplaying", "edit"],
    "lyrics": ["--shot-nowplaying-lyrics"],
    "lyrics-untimed": ["--shot-nowplaying-lyrics", "untimed"],
    "lyric-share": ["--shot-lyric-share"],
    "behind": ["--shot-behind-the-song"],
    "behind-end": ["--shot-behind-the-song", "end"],
    "queue": ["--shot-queue"],
    "play-on": ["--shot-play-on"],
    "play-on-offer": ["--shot-play-on", "offer"],
    "eq-simple": ["--shot-equalizer", "simple"],
    "eq-advanced": ["--shot-equalizer", "advanced"],
    "eq-describe": ["--shot-equalizer", "describe"],
    "song-volume": ["--shot-song-volume"],
    "info": ["--shot-track-info", "song"],
    "info-album": ["--shot-track-info", "album"],
    "chart-share": ["--shot-chart-share", "artists", "--seed-recent-scrobbles"],
    **{f"settings-{pane}": ["--shot-settings", str(pane)] for pane in range(8)},
    "add-flaccy-server": ["--shot-add-flaccy-server"],
    **{panel: ["--shot-panel", panel] for panel in PANELS},
    "make-playlist": ["--shot-make-playlist"],
    "artwork-editor": ["--shot-artwork-editor", "loaded"],
    "paywall": ["--shot-paywall"],
    "paywall-trial": ["--shot-paywall", "--trial-day", "3"],
    "paywall-back": ["--shot-paywall", "--trial-day", "9"],
    "paywall-ended": ["--shot-paywall", "--trial-day", "20"],
    "paywall-second": ["--shot-paywall", "--trial-day", "38"],
    "paywall-cancel": ["--shot-paywall", "--paywall-cancel-drill"],
    "showcase": ["--show-showcase", "--shot-showcase"],
}
WITHOUT_MUSIC = {
    "welcome": ["--shot-onboarding"],
    "home-empty": ["--hide-onboarding", "--shot-home", "empty"],
}


def compile_helper(out):
    library = out / "mac_layout_check.dylib"
    subprocess.run(["xcrun", "clang", "-fobjc-arc", "-dynamiclib", "-arch", "arm64", "-framework", "AppKit", "-framework",
                    "QuartzCore", "-o", str(library), str(LAYOUT / "mac_layout_check.m")], check=True)
    subprocess.run(["codesign", "-s", "-", "-f", str(library)], check=True, capture_output=True)
    return library


@contextlib.contextmanager
def invented_records():
    """The server Discover reads from while the walk is on."""
    server = subprocess.Popen([sys.executable, HERE / "discover/serve.py", "--demo", "--port", DISCOVER_PORT],
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        yield
    finally:
        server.terminate()
        server.wait()


def make_home(folder):
    """A home in which Flaccy has never run and has nothing to take over from the Mac app sold before it."""
    support = folder / "Library/Application Support/flaccy"
    support.mkdir(parents=True)
    (folder / "Library/Logs").mkdir()
    (support / ".handoff-complete").touch()
    return folder


def bring_forward(process):
    subprocess.run(["osascript", "-l", "JavaScript", "-e",
                    'ObjC.import("AppKit"); var app = $.NSRunningApplication.runningApplicationWithProcessIdentifier('
                    f'{process.pid}); if (!app.isNil()) app.activateWithOptions(3)'], capture_output=True)


def wants_own_home(screen):
    """The demo library is written once into a home and stays, so what must find nothing played or no music needs its own."""
    return screen in WITHOUT_MUSIC or "--no-history" in SCREENS[screen]


def look(a, library, home, language, region, screen):
    """Starts the app on one screen and gives back what the helper found there, once no further picture has come."""
    shots = home.parent / "shots"
    shots.mkdir(exist_ok=True)

    def pictures():
        return list(shots.glob("*.png"))

    result = a.out / f"{language}.part.json"
    result.unlink(missing_ok=True)
    for old in pictures():
        old.unlink()
    asked = WITHOUT_MUSIC.get(screen) or DEMO + SCREENS[screen]
    told = {"DYLD_INSERT_LIBRARIES": library, "CFFIXED_USER_HOME": home, "LAYOUT_OUT": result, "LAYOUT_SCREEN": screen,
            "LAYOUT_POST": OPEN_QUEUE if a.queue else "", "LAYOUT_DEFAULTS": SETTINGS, "FLACCY_SHOTS": shots, **DISCOVER}
    process = subprocess.Popen(
        [a.app / "Contents/MacOS/Flaccy", "--skip-keychain", "--window-size", a.size, "-AppleLanguages", f"({language})",
         "-AppleLocale", region, *MIRRORED.get(language, []), *(LIGHT if a.light else []),
         *([] if a.display is None else ["--window-screen", str(a.display)]), *asked],
        env={**os.environ, **{name: str(value) for name, value in told.items()}},
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    count, still, started = 0, 0.0, time.time()
    while time.time() - started < PATIENCE and process.poll() is None:
        time.sleep(STEP)
        bring_forward(process)
        still = still + STEP if count and count == len(pictures()) else 0.0
        count = len(pictures())
        if still >= QUIET and result.exists():
            break
    process.kill()
    process.wait()
    for number, picture in enumerate(sorted(pictures(), key=lambda p: p.stat().st_mtime)):
        shutil.move(picture, a.out / language / f"{screen}-{number}.png")
    rows = json.loads(result.read_text()) if count and result.exists() else [unanswered(screen, "no picture came of it")]
    result.unlink(missing_ok=True)
    return rows


def walk(a, library, language, region):
    (a.out / language).mkdir(parents=True, exist_ok=True)
    rows = []
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as shared:
        home = make_home(pathlib.Path(shared) / "home")
        for screen in a.screens:
            own = make_home(pathlib.Path(shared) / screen) if wants_own_home(screen) else home
            rows += look(a, library, own, language, region, screen)
    (a.out / f"{language}.json").write_text(json.dumps(rows, ensure_ascii=False))
    sheets(a, language, columns=2, rows=2, height=1180)
    print(time.strftime("%H:%M:%S"), language, len(rows), "screens", flush=True)
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("app", type=pathlib.Path)
    parser.add_argument("out", type=pathlib.Path)
    parser.add_argument("languages", nargs="*", metavar="LANGUAGE:REGION")
    parser.add_argument("--size", default="1100x700", metavar="WxH", help="how large the main window is, in points")
    parser.add_argument("--display", type=int, metavar="N",
                        help="which display to open the window on; what hangs out of the display is missing from the picture")
    parser.add_argument("--queue", action="store_true", help="look at each screen beside the open queue")
    parser.add_argument("--light", action="store_true", help="look at each screen in light mode, whatever the Mac is set to")
    parser.add_argument("--screens", type=lambda names: names.split(","), default=[*SCREENS, *WITHOUT_MUSIC])
    a = parser.parse_args()
    unknown = [screen for screen in a.screens if screen not in SCREENS and screen not in WITHOUT_MUSIC]
    if unknown:
        parser.error(f"no screen is called {', '.join(unknown)}")
    a.app, a.out = a.app.resolve(), a.out.resolve()
    a.out.mkdir(parents=True, exist_ok=True)
    temporary = pathlib.Path(subprocess.run(["getconf", "DARWIN_USER_TEMP_DIR"], capture_output=True, text=True, check=True).stdout.strip())
    with open(temporary / "flaccy-mac-layout-walk.lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        library, findings = compile_helper(a.out), {}
        with invented_records():
            for pair in a.languages or LANGUAGES:
                language, region = pair.split(":")
                findings[language] = walk(a, library, language, region)
        subprocess.run(["defaults", "delete", SETTINGS], capture_output=True)
    sys.exit(1 if summary(findings) else 0)


if __name__ == "__main__":
    main()
