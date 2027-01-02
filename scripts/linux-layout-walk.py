#!/usr/bin/env python3
"""Opens every page and dialog of Flaccy for Linux on a screen nobody sees, at four window widths, and reports what does not
fit: words that end in dots, controls squeezed below their size or hanging out of the window, rows that go on below their
edge, and controls only a mouse can reach. The client finds them itself (`linux/src/ui/cut_labels.rs`).

    scripts/linux-layout-walk.py CLIENT OUT [--sizes 420x800,1280x900] [--screens home,albums] [--jobs 4] [--settle 7] [--kept]

CLIENT is a built `flaccy`. OUT gets a picture of each page in OUT/<size>/, all pages of a size on one sheet beside that
folder, and report.json. The first run seeds a library of invented music in OUT/home, which the next ones use again.

Nothing here reaches the person at the desk: every client runs on an Xvfb of its own with a session bus that starts no
services, a sound sink that plays into nothing, folders of its own and a network with nothing on it but Discover's invented
world (`scripts/discover/serve.py`). Exits 1 when something was found.

Needs ffmpeg, Xvfb, dbus-run-session, ImageMagick, GStreamer's bad plugins (the silent sink) and user namespaces.
"""
import argparse
import concurrent.futures
import contextlib
import gzip
import json
import os
import re
import shlex
import shutil
import signal
import sqlite3
import subprocess
import sys
import tempfile
import time
from pathlib import Path

LINUX = Path(__file__).resolve().parent.parent / "linux"
DISCOVER = Path(__file__).resolve().parent / "discover"
DISCOVER_PORT = 8779
SIZES = ["420x800", "640x800", "900x760", "1280x900"]
FAIR_WIDTH = 90
PREFERENCES = ["general", "appearance", "sound", "song-volumes", "lyrics", "music-videos", "prepare", "library", "servers", "lastfm"]

DISCOVER_PAGES = {
    "home-today": "home",
    "discover": "page",
    "discover-low": "page@0.5",
    "discover-end": "page@1",
    "discover-album": "album",
    "discover-album-end": "album@1",
    "discover-wall": "wall:everything",
    "discover-filters": "filters:everything",
    "discover-search": "search:the",
    "discover-get-it": "get",
    "discover-owned": "own",
    "discover-hear": "hear",
    "search-discover": "find:songs the",
    "artist-lacking": "artist:Meridian Wolde",
}

SCREENS = {
    "home": {"HOME": "1"},
    "home-customize": {"HOME": "customize"},
    "home-dayone": {"HOME": "dayone"},
    "songs": {"VIEW": "songs"},
    "albums": {"VIEW": "albums"},
    "albums-wall": {"VIEW": "albums", "albums_view": "wall"},
    "albums-list": {"VIEW": "albums", "albums_view": "list"},
    "albums-carousel": {"VIEW": "albums", "albums_view": "carousel"},
    "artists": {"VIEW": "artists"},
    "genres": {"VIEW": "genres"},
    "playlists": {"VIEW": "playlists"},
    "stats": {"VIEW": "stats"},
    "year": {"VIEW": "stats", "YEAR": "1"},
    "wantlist": {"VIEW": "wantlist"},
    "downloads": {"VIEW": "downloads"},
    "guide": {"VIEW": "guide"},
    "album": {"DETAIL": "Parallax Hours"},
    "artist": {"ARTIST": "Meridian Wolde"},
    "genre": {"GENRES": "page", "GENRE": "Post-Rock"},
    "playlist": {"PLAYLIST_PAGE": "Late Night Drive"},
    "smart-playlist": {"SMART": "page"},
    "smart-editor": {"VIEW": "playlists", "SMART": "editor"},
    "search": {"SEARCH": "mer"},
    "queue": {"VIEW": "albums", "QUEUE": "1"},
    "lyrics": {"VIEW": "albums", "LYRICS": "1"},
    "behind-the-song": {"VIEW": "albums", "NOTES": "1"},
    "player": {"NOWPLAYING": "1"},
    "player-lyrics": {"NOWPLAYING": "1", "NP_PANELS": "lyrics"},
    "player-queue": {"NOWPLAYING": "1", "NP_PANELS": "queue"},
    "player-both": {"NOWPLAYING": "1", "NP_PANELS": "both"},
    "player-notes": {"NOWPLAYING": "1", "NP_PANELS": "notes"},
    "song-info": {"VIEW": "songs", "TRACK_INFO": "song"},
    "album-info": {"VIEW": "albums", "TRACK_INFO": "album"},
    "song-volume": {"VIEW": "songs", "SONG_VOLUME": "30"},
    "hidden-songs": {"VIEW": "songs", "HIDDEN_SONGS": "3"},
    "hidden-songs-none": {"VIEW": "songs", "HIDDEN_SONGS": "0"},
    "album-volume": {"DETAIL": "Parallax Hours", "ALBUM_VOLUME": "-40"},
    "equalizer": {"VIEW": "albums", "EQ_UI": "1"},
    "lyric-share": {"VIEW": "albums", "LYRIC_SHARE": "1"},
    "lyric-meaning": {"VIEW": "albums", "MEANING": "1"},
    "chart-share": {"VIEW": "stats", "CHART_SHARE": "artists", "settle": 12},
    "artwork-editor": {"VIEW": "albums", "ARTWORK": "Parallax Hours|Meridian Wolde"},
    "playlist-cover": {"VIEW": "playlists", "PLAYLIST_COVER": "editor"},
    "add-server": {"PREFS": "servers", "SERVER_UI": "dialog"},
    "server": {"PREFS": "servers", "SERVER_UI": "detail"},
    "about": {"ABOUT": "1"},
    **{name: {"VIEW": "discover", "DISCOVER": screen, "settle": 30 if screen == "hear" else 12} for name, screen in DISCOVER_PAGES.items()},
    **{f"settings-{page}": {"PREFS": page} for page in PREFERENCES},
}

BUS = """<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>session</type>
  <listen>unix:tmpdir=/tmp</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow send_destination="*" eavesdrop="true"/>
    <allow eavesdrop="true"/>
    <allow own="*"/>
  </policy>
</busconfig>
"""


def in_its_folder(client, out):
    """The client beside its own icons and themes, where it looks for them, wherever it was built."""
    folder = out / "client"
    folder.mkdir(exist_ok=True)
    placed, data = folder / client.name, folder / "data"
    placed.unlink(missing_ok=True)
    try:
        os.link(client, placed)
    except OSError:
        shutil.copy2(client, placed)
    data.unlink(missing_ok=True)
    data.symlink_to(LINUX / "data")
    return placed


def stop(process):
    """Ends a process with everything it started, none of which may outlive the walk."""
    with contextlib.suppress(ProcessLookupError):
        os.killpg(process.pid, signal.SIGKILL)
    process.wait()


@contextlib.contextmanager
def hidden_screen(width, height):
    """A display of its own, on the first number nobody uses. Its pointer rests in the middle, so a screen more than twice a
    window's size keeps it off the window."""
    reads, writes = os.pipe()
    screen = subprocess.Popen(
        ["Xvfb", "-displayfd", str(writes), "-screen", "0", f"{width}x{height}x24", "-nolisten", "tcp"],
        pass_fds=[writes], start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    os.close(writes)
    try:
        with os.fdopen(reads) as told:
            number = told.readline().strip()
        if not number:
            sys.exit("Xvfb did not start.")
        yield f":{number}"
    finally:
        stop(screen)


def beside(world, command):
    """`command` with Discover's invented world served beside it, on the network the two have to themselves. It starts
    once the world answers: a client that asks too early only says that it needs a connection."""
    serve = [sys.executable, str(DISCOVER / "serve.py"), str(world), "--port", str(DISCOVER_PORT), "--covers", str(DISCOVER / "demo/covers")]
    answers = f"until (exec 3<>/dev/tcp/127.0.0.1/{DISCOVER_PORT}) 2>/dev/null; do sleep 0.05; done"
    return ["bash", "-c", f'ip link set lo up; {shlex.join(serve)} >/dev/null 2>&1 & {answers}; exec "$@"', "bash", *command]


@contextlib.contextmanager
def running(client, home, display, demo, log, world):
    """The client in demo mode with `home` as its folders, off the network and away from the person's bus and sound."""
    environment = {name: value for name, value in os.environ.items() if name not in {
        "DBUS_SESSION_BUS_ADDRESS", "AT_SPI_BUS_ADDRESS", "WAYLAND_DISPLAY", "PULSE_SERVER", "PIPEWIRE_REMOTE",
    } and not name.startswith("FLACCY_")}
    runtime = home / "run"
    runtime.mkdir(mode=0o700, exist_ok=True)
    environment |= {
        "XDG_CONFIG_HOME": f"{home}/config", "XDG_DATA_HOME": f"{home}/data", "XDG_CACHE_HOME": f"{home}/cache",
        "XDG_STATE_HOME": f"{home}/state", "XDG_RUNTIME_DIR": str(runtime), "DISPLAY": display, "GDK_BACKEND": "x11",
        "GSK_RENDERER": "cairo", "LIBGL_ALWAYS_SOFTWARE": "1", "GST_PLUGIN_FEATURE_RANK": "fakeaudiosink:MAX", "FLACCY_DEMO": "1",
        **{f"FLACCY_DISCOVER_{name}": f"http://127.0.0.1:{DISCOVER_PORT}{path}" for name, path in [("URL", ""), ("COVERS", "/covers"), ("APPLE", "/apple")]},
        **{"FLACCY_GENRE" if name == "GENRE" else f"FLACCY_DEMO_{name}": value for name, value in demo.items()},
    }
    bus = home / "bus.conf"
    bus.write_text(BUS)
    with open(log, "w") as output:
        process = subprocess.Popen(
            ["unshare", "--map-root-user", "--net", "--mount", "--pid", "--fork", "--mount-proc", "--kill-child",
             *beside(world, ["dbus-run-session", f"--config-file={bus}", "--", str(client)])],
            env=environment, stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.STDOUT, start_new_session=True,
        )
        try:
            yield process
        finally:
            stop(process)


def invented_world(out):
    """Discover's files as of today, and what its albums and artists are called."""
    world = out / "world"
    shutil.rmtree(world, ignore_errors=True)
    subprocess.run([sys.executable, DISCOVER / "demo/demo.py", world], check=True, stdout=subprocess.DEVNULL)
    lines = [line.split("\t") for line in gzip.decompress((world / "catalog.bin").read_bytes()).decode().splitlines()]
    return world, {name for line in lines if line[0] in ("a", "r") for name in line[2:4] if name}


def seeded_home(client, out, world):
    """The home every page starts from: a library of invented music, listened to for a year."""
    home = out / "home"
    if (home / "seeded").exists():
        return home
    shutil.rmtree(home, ignore_errors=True)
    config = home / "config/flaccy/config.toml"
    config.parent.mkdir(parents=True)
    config.write_text(f"music_dir = {json.dumps(str(home / 'music'))}\n")
    print("seeding a library", flush=True)
    subprocess.run([LINUX / "demo-seed.sh", home / "music"], check=True, stdout=subprocess.DEVNULL)
    log = out / "scan.log"
    with hidden_screen(1280, 900) as display, running(client, home, display, {"VIEW": "albums"}, log, world):
        deadline = time.monotonic() + 60
        while "library debut recorded" not in log.read_text(errors="replace"):
            if time.monotonic() > deadline:
                sys.exit(f"The client did not scan the library within a minute, see {log}.")
            time.sleep(0.5)
        time.sleep(3)
    library = home / "data/flaccy/library.sqlite"
    subprocess.run([sys.executable, LINUX / "demo-seed-stats.py", library], check=True, stdout=subprocess.DEVNULL)
    with contextlib.closing(sqlite3.connect(library)) as database:
        database.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    (home / "seeded").touch()
    return home


def dressed(config, wishes):
    """The settings file with the wishes of one screen written over it."""
    kept = [line for line in config.splitlines() if line.partition("=")[0].strip() not in wishes]
    return "\n".join([f"{name} = {json.dumps(value)}" for name, value in wishes.items()] + kept) + "\n"


def names_in(home):
    """What the library's songs, albums, artists and playlists are called."""
    asked = "SELECT title FROM tracks UNION SELECT artist FROM tracks UNION SELECT albumTitle FROM tracks UNION SELECT name FROM playlists"
    with contextlib.closing(sqlite3.connect(home / "data/flaccy/library.sqlite")) as database:
        return {name for (name,) in database.execute(f"{asked} UNION SELECT title FROM wantlist")}


def is_a_long_name(finding, names):
    """A name out of the library may end in dots, as long as the page left it a fair width."""
    cut = re.match(r'cut: "(.*)" at (\d+) px', finding)
    return bool(cut) and cut[1] in names and int(cut[2]) >= FAIR_WIDTH


def look(client, home, world, names, out, size, name, settle, kept):
    """One page at one window size: its picture, and what the client says does not fit. With kept, the dialogs it opens are
    closed again and those that stay in memory are what it finds."""
    wanted = dict(SCREENS[name])
    settle = max(settle, wanted.pop("settle", 0))
    wishes = {key: wanted.pop(key) for key in [key for key in wanted if key.islower()]}
    width, height = map(int, size.split("x"))
    folder = out / size
    folder.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out, prefix=".page-") as scratch:
        own = Path(scratch)
        for part in ["config", "data", "cache"]:
            shutil.copytree(home / part, own / part)
        settings = own / "config/flaccy/config.toml"
        settings.write_text(dressed(settings.read_text(), wishes))
        log = own / "client.log"
        demo = {"KEPT" if kept else "CUT": "1", "SIZE": size, **wanted}
        with hidden_screen(max(2 * width + 100, 2200), max(2 * height + 100, 1700)) as display, running(client, own, display, demo, log, world) as process:
            time.sleep(settle)
            ended = process.poll() is not None
            subprocess.run(["import", "-window", "root", "-display", display, "-trim", "+repage", folder / f"{name}.png"], check=False)
        said = log.read_text(errors="replace")
    found = sorted({finding for finding in re.findall(r"\[layout\] (.+)", said) if not is_a_long_name(finding, names)})
    found += sorted({line[:200] for line in said.splitlines() if re.search(r"panicked at|-CRITICAL \*\*", line)})
    if "DISCOVER" in wanted and not re.search(r"DISCOVER SHOTS DONE$", said, re.MULTILINE):
        found.append("the page did not come in time or came without its catalog")
    found += re.findall(r"(?:PREVIEWS|OWN) DRILL FAILED.*", said)
    return found + (["the client ended by itself"] if ended else [])


def sheet(folder, names):
    """All pages of one window size on one picture, for a look at them side by side."""
    pictures = [folder / f"{name}.png" for name in names if (folder / f"{name}.png").exists()]
    if pictures:
        subprocess.run(
            ["magick", "montage", "-label", "%t", *pictures, "-resize", "480x480", "-geometry", "+8+8", "-tile", "7x", f"{folder}.png"],
            check=False,
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("client", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--sizes", default=",".join(SIZES))
    parser.add_argument("--screens", default=",".join(SCREENS))
    parser.add_argument("--jobs", type=int, default=4, help="clients open at a time, about 300 MB each")
    parser.add_argument("--settle", type=float, default=7, help="seconds a page gets before it is judged")
    parser.add_argument("--kept", action="store_true", help="close every dialog instead and name those that stay in memory")
    wanted = parser.parse_args()
    settle = max(wanted.settle, 12) if wanted.kept else wanted.settle
    names, sizes = wanted.screens.split(","), wanted.sizes.split(",")
    if unknown := [name for name in names if name not in SCREENS]:
        parser.error(f"no screen called {', '.join(unknown)}; there are {', '.join(SCREENS)}")
    if missing := [tool for tool in ["Xvfb", "dbus-run-session", "unshare", "ip", "ffmpeg", "import", "magick"] if not shutil.which(tool)]:
        parser.error(f"install {', '.join(missing)} first")
    out = wanted.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    client = in_its_folder(wanted.client.resolve(), out)
    world, albums = invented_world(out)
    home = seeded_home(client, out, world)
    known = names_in(home) | albums
    report = []
    with concurrent.futures.ThreadPoolExecutor(wanted.jobs) as pool:
        looks = [(size, name, pool.submit(look, client, home, world, known, out, size, name, settle, wanted.kept)) for size in sizes for name in names]
        for size, name, answer in looks:
            found = answer.result()
            report.append({"size": size, "screen": name, "found": found})
            print(f"{size} {name}: {'fits' if not found else ''}", *[f"  {finding}" for finding in found], sep="\n", flush=True)
    for size in sizes:
        sheet(out / size, names)
    (out / "report.json").write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    wrong = [entry for entry in report if entry["found"]]
    print(f"{len(report)} pages looked at, {len(wrong)} with something that does not fit")
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
