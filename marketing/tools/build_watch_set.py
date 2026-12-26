#!/usr/bin/env python3
"""Frames the Apple Watch store set (422x514, Apple Watch Ultra) from the screens capture_watch.sh took.

  build_watch_set.py --raw RAW_DIR --out OUT_DIR [--locales en-US,de-DE,...]

RAW_DIR holds <store folder>/<screen>.png. The bezel comes from `frames`; the band runs out of the picture, so the screen
stays as large as a whole watch case allows.
"""
import argparse
import os
import sys

from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import compose as c  # noqa: E402

SIZE = (422, 514)
SCALE = 4
CASE_WIDTH = 0.94
SCREENS = [("continue", c.BLUE), ("nowplaying", c.VIOLET), ("library", c.TEAL), ("album", c.CORAL), ("receiving", c.BLUE)]


def frame(raw, accent, index, out):
    """One screen on the wrist: the whole case centred, the band cut by the picture's edges."""
    big = (SIZE[0] * SCALE, SIZE[1] * SCALE)
    glows = [(big[0] * 0.2, big[1] * 0.1, 1500, accent, 0.42), (big[0] * 0.9, big[1] * 0.95, 1300, accent, 0.26)]
    canvas = c.backdrop(index, len(SCREENS), big, glows)
    watch = Image.open(c.frame_device(raw, "Black + Ocean Band Translucent Black", "Watch Ultra 4")).convert("RGBA")
    watch = watch.crop(watch.getchannel("A").getbbox())
    width = int(big[0] * CASE_WIDTH)
    watch = watch.resize((width, int(watch.height * width / watch.width)), Image.LANCZOS)
    canvas.alpha_composite(watch.crop((0, (watch.height - big[1]) // 2, width, (watch.height + big[1]) // 2)),
                           ((big[0] - width) // 2, 0))
    canvas.convert("RGB").resize(SIZE, Image.LANCZOS).save(out, "PNG", optimize=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--raw", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--locales", default="")
    args = parser.parse_args()
    for locale in [x for x in args.locales.split(",") if x] or sorted(os.listdir(args.raw)):
        os.makedirs(os.path.join(args.out, locale), exist_ok=True)
        for index, (screen, accent) in enumerate(SCREENS):
            out = os.path.join(args.out, locale, f"{index + 1:02d}-{screen}.png")
            frame(os.path.join(args.raw, locale, f"{screen}.png"), accent, index, out)
        print("wrote", locale, flush=True)


if __name__ == "__main__":
    main()
