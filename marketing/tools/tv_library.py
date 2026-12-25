#!/usr/bin/env python3
"""The invented household the Apple TV pictures are taken in: a music folder for a throwaway Flaccy Server, and the year its
people spent with it. The albums, songs and covers are Discover's invented world (scripts/discover/demo).

  tv_library.py files MUSIC_DIR                      writes the albums as silent FLAC files with tags, covers and lyrics
  tv_library.py life URL --user NAME                 plays, loves and playlists, through the server's OpenSubsonic API
                                                     (the password comes from FLACCY_DEMO_PASSWORD)
"""
import argparse
import concurrent.futures
import datetime
import json
import os
import pathlib
import random
import shutil
import subprocess
import sys
import tempfile
import urllib.parse
import urllib.request

APP = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(APP / "scripts/discover/demo"))
from demo import World  # noqa: E402
from world import HERE, named  # noqa: E402

TODAY = datetime.date(2026, 12, 25)
HERO = ("Meridian Wolde", "Slow Machine")
WORDS = """[00:11.40]Headlights bleed across the ceiling
[00:15.90]I count the seconds like they owe me
[00:20.60]A slow machine that keeps on turning
[00:25.30]Warm hum of everything you told me
[00:33.10]So let it idle, let it wander
[00:37.80]The engine of a quiet morning
[00:42.50]We are the miles we never squandered
[00:47.60]The long road learning how to hold me
[00:55.00]Slow machine, keep the light on
[00:59.70]Slow machine, don't let go
[01:04.40]Every ending is a corner
[01:09.10]Every corner, somewhere warmer
"""
PLAYLISTS = {
    "Sunday Slow": ["Aurorae", "Tidal Glass", "Midnatt", "Lantern Year"],
    "Deep Focus": ["Almagest", "Signal Bloom", "Overwinter", "Cathedral of Small Machines"],
    "Rain on the Roof": ["Cassini", "Greenhouse Hymns", "Longshore Drift"],
    "Night Drive": ["Nightglow", "Parallax Hours", "Radio Silence", "Sunset Expressway"],
}
FAVOURITES = ["Parallax Hours", "Cassini", "Aurorae", "Midnatt", "Ember & Ash", "Signal Bloom", "Tidal Glass", "Field Lines",
              "Greenhouse Hymns", "Vantablack Sun", "A Map of the Quiet Zone", "Slow Thunder"]


def albums():
    """Every album that is out and has a picture."""
    world = World(TODAY)
    return [album for album in world.albums if world.is_out(album) and (HERE / "covers" / f"{named(album)}.jpg").exists()]


def quality(album):
    """The bits and the rate of an album, the same every time; the hero's are those its other store pictures show."""
    if album["by"] == HERO[0]:
        return 24, 96000
    chance = random.Random(album["title"])
    return chance.choice([(24, 96000), (24, 96000), (24, 48000), (24, 192000), (16, 44100)])


def write_silence(folder, bits, rate, seconds):
    target = folder / f"{bits}-{rate}-{seconds}.flac"
    if not target.exists():
        subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", f"anullsrc=r={rate}:cl=stereo", "-t", str(seconds),
                        "-sample_fmt", "s16" if bits == 16 else "s32", "-bits_per_raw_sample", str(bits), "-c:a", "flac", str(target)], check=True)
    return target


def write_song(root, silences, album, track):
    bits, rate = quality(album)
    folder = root / album["by"].replace("/", "-") / album["title"].replace("/", "-")
    folder.mkdir(parents=True, exist_ok=True)
    song = folder / f"{track['number']:02d} - {track['title'].replace('/', '-')}.flac"
    if song.exists():
        return
    with tempfile.TemporaryDirectory(dir=silences) as own:
        silence = write_silence(pathlib.Path(own), bits, rate, track["seconds"])
        tags = {"TITLE": track["title"], "ARTIST": album["by"], "ALBUMARTIST": album["by"], "ALBUM": album["title"],
                "DATE": str(album["date"].year), "TRACKNUMBER": str(track["number"]), "GENRE": album["genres"][0]}
        subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", str(silence), "-i", str(HERE / "covers" / f"{named(album)}.jpg"), "-map", "0:a", "-map", "1:v",
                        "-c", "copy", *[part for key, value in tags.items() for part in ("-metadata", f"{key}={value}")],
                        "-metadata:s:v", "comment=Cover (front)", "-disposition:v:0", "attached_pic", str(song)], check=True)
    if (album["by"], track["title"]) == HERO:
        song.with_suffix(".lrc").write_text(WORDS)


def write_files(root):
    root.mkdir(parents=True, exist_ok=True)
    silences = pathlib.Path(tempfile.mkdtemp(dir=root.parent))
    try:
        with concurrent.futures.ThreadPoolExecutor(8) as pool:
            list(pool.map(lambda job: write_song(root, silences, *job), [(album, track) for album in albums() for track in album["tracks"]]))
    finally:
        shutil.rmtree(silences)
    print(sum(1 for _ in root.rglob("*.flac")), "songs in", len(list(root.glob("*/*"))), "albums")


class Server:
    def __init__(self, url, user):
        self.url, self.login = url.rstrip("/"), {"u": user, "p": os.environ["FLACCY_DEMO_PASSWORD"], "v": "1.16.1", "c": "tv-pictures", "f": "json"}

    def ask(self, method, pairs=()):
        body = urllib.parse.urlencode([*self.login.items(), *pairs]).encode()
        with urllib.request.urlopen(f"{self.url}/rest/{method}", body, timeout=60) as reply:
            answer = json.load(reply)["subsonic-response"]
        if answer["status"] != "ok":
            raise SystemExit(f"{method}: {answer['error']['message']}")
        return answer

    def albums(self):
        found, page = {}, []
        while page or not found:
            page = self.ask("getAlbumList2", [("type", "alphabeticalByName"), ("size", 500), ("offset", len(found))])["albumList2"].get("album", [])
            if not page:
                break
            found.update({album["name"]: album["id"] for album in page})
        return found


def live(url, user):
    """A year of evenings: favourites come back often, the rest now and then, and last night ended in Parallax Hours."""
    server, chance = Server(url, user), random.Random(2026)
    ids = server.albums()
    songs = {name: server.ask("getAlbum", [("id", album)])["album"]["song"] for name, album in ids.items()}
    now = datetime.datetime.combine(TODAY, datetime.time(9, 41))
    plays = []
    for back in range(380, 0, -1):
        evening = now - datetime.timedelta(days=back, hours=-9)
        for _ in range(chance.choice([0, 1, 1, 2])):
            name = chance.choice(FAVOURITES) if chance.random() < 0.6 else chance.choice(sorted(songs))
            for song in songs[name][: chance.randint(2, 9)]:
                plays.append((song["id"], evening))
                evening += datetime.timedelta(seconds=song["duration"])
    evening = now - datetime.timedelta(hours=12)
    for song in songs["Parallax Hours"][:4]:
        plays.append((song["id"], evening))
        evening += datetime.timedelta(seconds=song["duration"])
    for start in range(0, len(plays), 50):
        batch = plays[start : start + 50]
        server.ask("scrobble", [("id", song) for song, _ in batch] + [("time", int(when.timestamp() * 1000)) for _, when in batch])
    loved = [song["id"] for name in FAVOURITES for song in chance.sample(songs[name], 2)] + [song["id"] for song in songs["Parallax Hours"] if song["title"] == HERO[1]]
    server.ask("star", [("id", song) for song in dict.fromkeys(loved)])
    for name, picks in PLAYLISTS.items():
        server.ask("createPlaylist", [("name", name), *[("songId", song["id"]) for pick in picks for song in songs[pick][:4]]])
    print(len(plays), "plays,", len(set(loved)), "loved,", len(PLAYLISTS), "playlists")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("files").add_argument("folder", type=pathlib.Path)
    life = commands.add_parser("life")
    life.add_argument("url")
    life.add_argument("--user", default="flaccy")
    args = parser.parse_args()
    if args.command == "files":
        write_files(args.folder)
    else:
        live(args.url, args.user)


if __name__ == "__main__":
    main()
