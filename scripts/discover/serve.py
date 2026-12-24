#!/usr/bin/env python3
"""Serves a folder of Discover's files the way their own address does, for a debug build to read.

    scripts/discover/serve.py <folder> [--port 8770] [--covers <folder>] [--slow <seconds>] [--fail]
    scripts/discover/serve.py --demo [--today 2026-12-24] [--port 8770]

The folder holds what `flaccy-discover catalogue` and `day` write: catalog.bin, feed.bin, charts/ and albums/. --demo writes
and serves the invented world of scripts/discover/demo instead, with its covers and its songs. A debug build reads it with

    FLACCY_DISCOVER_URL=http://127.0.0.1:8770          the files
    FLACCY_DISCOVER_COVERS=http://127.0.0.1:8770/covers  the pictures: .../<name>.jpg/600x600bb.jpg is <name>.jpg of --covers
    FLACCY_DISCOVER_APPLE=http://127.0.0.1:8770/apple    what Apple's lookups say of an album, and half a minute of music

The files at http://127.0.0.1:8770/de are the same with the stories the invented world tells in German. --today dates that
world from another day; with FLACCY_DISCOVER_DAY=2026-12-24 a debug build lives on that day, so a picture can be taken again.
--slow holds every answer back and --fail answers 503, to see the page wait and fail.
"""
import argparse
import atexit
import datetime
import http.server
import io
import math
import pathlib
import re
import shutil
import signal
import struct
import sys
import tempfile
import time
import urllib.parse
import wave

HERE = pathlib.Path(__file__).resolve().parent


def sample(seconds=30, rate=16_000):
    """Half a minute of slow chords, so a preview has something of its own to play."""
    chords = [(220.0, 261.63, 329.63), (174.61, 220.0, 261.63), (196.0, 246.94, 293.66), (164.81, 207.65, 246.94)]
    frames = bytearray()
    for at in range(seconds * rate):
        now = at / rate
        chord, into = chords[int(now / 2.5) % 4], now % 2.5
        swell = min(into / 0.3, 1) * min((2.5 - into) / 0.6, 1)
        value = sum(math.sin(2 * math.pi * tone * now) + 0.4 * math.sin(4 * math.pi * tone * now) for tone in chord) / 6
        frames += struct.pack("<h", int(9_000 * swell * value))
    out = io.BytesIO()
    with wave.open(out, "wb") as sound:
        sound.setnchannels(1)
        sound.setsampwidth(2)
        sound.setframerate(rate)
        sound.writeframes(bytes(frames))
    return out.getvalue()


def handler(folder, covers, slow, fails):
    known = {f"/{file.relative_to(folder).as_posix()}": file for file in folder.rglob("*.bin")}
    music = sample() if (folder / "apple").is_dir() else b""

    def found(path):
        """The file at a path, and under a language that has none of its own the one everybody gets."""
        return known.get(path) or known.get("/" + path.split("/", 2)[-1])

    class Handler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def reply(self, status, body=b"", headers=()):
            self.send_response(status)
            for name, value in headers:
                self.send_header(name, value)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            time.sleep(slow)
            address = urllib.parse.urlsplit(self.path)
            path = address.path
            if fails:
                self.reply(503)
            elif path.startswith("/covers/") and covers:
                self.cover([piece for piece in path.split("/") if piece])
            elif path == "/apple/preview.wav":
                self.part(music, "audio/wav")
            elif path.startswith("/apple/"):
                self.lookup(path, urllib.parse.parse_qs(address.query))
            elif file := found(path):
                self.file(file)
            else:
                self.reply(404)

        def file(self, file):
            tag = f'"{file.stat().st_mtime_ns}"'
            if self.headers.get("If-None-Match", "").replace("W/", "", 1) == tag:
                return self.reply(304, headers=[("ETag", tag)])
            self.reply(200, file.read_bytes(), [("ETag", tag), ("Content-Encoding", "gzip"), ("Content-Type", "text/plain; charset=utf-8")])

        def cover(self, pieces):
            file = covers / f"{pathlib.PurePosixPath(pieces[-2]).stem}.jpg"
            self.reply(200, file.read_bytes(), [("Content-Type", "image/jpeg")]) if file.exists() else self.reply(404)

        def lookup(self, path, asked):
            """The songs of an album by its id; a search finds nothing, since the world has everything already."""
            file = folder / "apple" / f"{asked.get('id', ['none'])[0]}.json"
            is_there = path.endswith("/lookup") and re.fullmatch(r"\d+", asked.get("id", [""])[0]) and file.exists()
            answer = file.read_text() if is_there else '{"resultCount":0,"results":[]}'
            self.reply(200, answer.replace("{here}", f"http://{self.headers['Host']}").encode(), [("Content-Type", "text/javascript; charset=utf-8")])

        def part(self, body, kind):
            """The bytes a player asked for, which it takes in pieces."""
            asked = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
            if not asked:
                return self.reply(200, body, [("Content-Type", kind), ("Accept-Ranges", "bytes")])
            first, last = int(asked[1]), min(int(asked[2] or len(body) - 1), len(body) - 1)
            self.reply(206, body[first:last + 1], [("Content-Type", kind), ("Accept-Ranges", "bytes"), ("Content-Range", f"bytes {first}-{last}/{len(body)}")])

        def log_message(self, form, *arguments):
            print(form % arguments, flush=True)

    return known, Handler


def demo(today):
    """The invented world as of a day, in a folder of its own that goes when the server does."""
    sys.path.insert(0, str(HERE / "demo"))
    from demo import write
    folder = pathlib.Path(tempfile.mkdtemp(prefix="discover-demo-"))
    atexit.register(shutil.rmtree, folder, ignore_errors=True)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    write(folder, today)
    return folder


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("folder", type=pathlib.Path, nargs="?")
    parser.add_argument("--demo", action="store_true")
    parser.add_argument("--today", type=datetime.date.fromisoformat, default=datetime.date.today())
    parser.add_argument("--port", type=int, default=8770)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--covers", type=pathlib.Path)
    parser.add_argument("--slow", type=float, default=0)
    parser.add_argument("--fail", action="store_true")
    options = parser.parse_args()
    if not options.demo and not options.folder:
        parser.error("name a folder or say --demo")
    folder = demo(options.today) if options.demo else options.folder
    covers = options.covers or (HERE / "demo" / "covers" if options.demo else None)
    known, answers = handler(folder, covers, options.slow, options.fail)
    server = http.server.ThreadingHTTPServer((options.host, options.port), answers)
    print(f"{len(known)} files on http://{options.host}:{options.port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
