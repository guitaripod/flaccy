#!/usr/bin/env python3
"""Serves a folder of Discover's files the way their own address does, for a debug build to read.

    scripts/discover/serve.py <folder> [--port 8770] [--covers <folder>] [--slow <seconds>] [--fail]

The folder holds what `flaccy-discover catalogue` and `day` write: catalog.bin, feed.bin, charts/ and albums/.
A debug build reads it with FLACCY_DISCOVER_URL=http://127.0.0.1:8770. With --covers, pictures come from that folder too
(FLACCY_DISCOVER_COVERS=http://127.0.0.1:8770/covers): a request for .../<id>/600x600bb.jpg is answered with <id>.jpg.
--slow holds every answer back and --fail answers 503, to see the page wait and fail.
"""
import argparse
import http.server
import pathlib
import time


def handler(folder, covers, slow, fails):
    known = {f"/{file.relative_to(folder).as_posix()}": file for file in folder.rglob("*.bin")}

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
            tag = f'"{known[path].stat().st_mtime_ns}"'
            if self.headers.get("If-None-Match", "").replace("W/", "", 1) == tag:
                return self.reply(304, headers=[("ETag", tag)])
            self.reply(200, known[path].read_bytes(), [("ETag", tag), ("Content-Encoding", "gzip"), ("Content-Type", "text/plain; charset=utf-8")])

        def log_message(self, form, *arguments):
            print(form % arguments, flush=True)

    return known, Handler


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("folder", type=pathlib.Path)
    parser.add_argument("--port", type=int, default=8770)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--covers", type=pathlib.Path)
    parser.add_argument("--slow", type=float, default=0)
    parser.add_argument("--fail", action="store_true")
    options = parser.parse_args()
    known, answers = handler(options.folder, options.covers, options.slow, options.fail)
    server = http.server.ThreadingHTTPServer((options.host, options.port), answers)
    print(f"{len(known)} files on http://{options.host}:{options.port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
