#!/usr/bin/env python3
"""Serves a folder of Discover's files the way flaccy-api does, for a debug build to read.

    scripts/discover/serve.py <folder> [--port 8770] [--covers <folder>] [--slow <seconds>] [--fail]

The folder holds what `flaccy-discover catalogue` and `day` write: catalog.gz, feed.gz, charts.pack and albums.pack.
A debug build reads it with FLACCY_DISCOVER_URL=http://127.0.0.1:8770. With --covers, pictures come from that folder too
(FLACCY_DISCOVER_COVERS=http://127.0.0.1:8770/covers): a request for .../<id>/600x600bb.jpg is answered with <id>.jpg.
--slow holds every answer back and --fail answers 503, to see the page wait and fail.
"""
import argparse
import http.server
import pathlib
import struct
import time


def parts(pack):
    """The parts of a pack by name: after "FDP1" and a count, 16 bytes each for name, offset, length and hash."""
    assert pack[:4] == b"FDP1", "not a pack"
    count = struct.unpack_from("<I", pack, 4)[0]
    found = {}
    for place in range(count):
        name, offset, length, digest = struct.unpack_from("<4sIII", pack, 8 + 16 * place)
        found[name.decode().strip()] = (pack[offset : offset + length], "%08x" % digest)
    return found


def answers(folder):
    """Every path the server knows, with its gzip bytes and its tag."""
    known = {}
    for name in ("catalog", "feed"):
        file = folder / f"{name}.gz"
        if file.exists():
            known[f"/v1/discover/{name}"] = (file.read_bytes(), str(file.stat().st_mtime_ns))
    for name in ("charts", "albums"):
        file = folder / f"{name}.pack"
        if file.exists():
            for part, answer in parts(file.read_bytes()).items():
                known[f"/v1/discover/{name}/{part}"] = answer
    return known


def handler(known, covers, slow, fails):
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
            path = self.path.split("?")[0]
            if fails:
                return self.reply(503)
            if path.startswith("/covers/") and covers:
                pieces = [piece for piece in path.split("/") if piece]
                file = covers / f"{pathlib.PurePosixPath(pieces[-2]).stem}.jpg"
                return self.reply(200, file.read_bytes(), [("Content-Type", "image/jpeg")]) if file.exists() else self.reply(404)
            if path not in known:
                return self.reply(404)
            body, tag = known[path]
            tag = f'"{tag}"'
            if self.headers.get("If-None-Match", "").replace("W/", "", 1) == tag:
                return self.reply(304, headers=[("ETag", tag)])
            self.reply(200, body, [("ETag", tag), ("Content-Encoding", "gzip"), ("Content-Type", "text/plain; charset=utf-8")])

        def log_message(self, form, *arguments):
            print(form % arguments, flush=True)

    return Handler


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("folder", type=pathlib.Path)
    parser.add_argument("--port", type=int, default=8770)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--covers", type=pathlib.Path)
    parser.add_argument("--slow", type=float, default=0)
    parser.add_argument("--fail", action="store_true")
    options = parser.parse_args()
    known = answers(options.folder)
    server = http.server.ThreadingHTTPServer((options.host, options.port), handler(known, options.covers, options.slow, options.fail))
    print(f"{len(known)} answers on http://{options.host}:{options.port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
