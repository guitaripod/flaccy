#!/usr/bin/env python3
"""Draws the pictures under the covers of Discover's invented catalogue, on the machine with ComfyUI.

    pictures.py <comfy.py> <folder> [title ...]

Every album of library.json and world.json with a "picture" gets <folder>/<name>.png, unless it is there already; titles
draw only those, again. "seed" in an album's line picks another take. covers.py sets the type on them.
"""
import pathlib
import shutil
import subprocess
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from world import named, wanted  # noqa: E402

ALWAYS = "Full bleed, the picture fills the square from edge to edge. No text, no letters, no logos, no watermark, no border, no frame, no paper edges."


def main():
    comfy, folder, titles = sys.argv[1], pathlib.Path(sys.argv[2]), sys.argv[3:]
    folder.mkdir(parents=True, exist_ok=True)
    for album in wanted(lambda album: "picture" in album and (not titles or album["title"] in titles)):
        out = folder / f"{named(album)}.png"
        if out.exists() and not titles:
            continue
        prompt = folder / "prompt.txt"
        prompt.write_text(f"{album['picture']}. {ALWAYS}\n")
        command = [sys.executable, comfy, "klein", "--prompt-file", str(prompt), "--width", "1024", "--height", "1024", "--steps", "28",
                   "--seeds", str(album.get("seed", 1)), "--prefix", f"flaccy-demo/{named(album)}"]
        made = subprocess.run(command, capture_output=True, text=True)
        if made.returncode:
            sys.exit(f"{album['title']}: {made.stderr or made.stdout}")
        shutil.move(made.stdout.split()[0], out)
        print(out.name, flush=True)


if __name__ == "__main__":
    main()
