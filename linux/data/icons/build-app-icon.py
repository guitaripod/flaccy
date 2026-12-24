#!/usr/bin/env python3
"""Draws Flaccy's app icon for Linux from the Mac's, needs Pillow.

    python3 linux/data/icons/build-app-icon.py

Apple rounds an app's square picture itself. A Linux desktop shows it as it is,
so the corners are cut here and the picture gets the narrow margin the desktop's
other icons have.
"""
from pathlib import Path

from PIL import Image, ImageDraw

NAME = "cc.midgarcorp.Flaccy.png"
SIZES = (16, 32, 48, 64, 128, 256, 512)
MARGIN = 0.07
CORNER = 0.23
FINER = 8
HICOLOR = Path(__file__).resolve().parent / "hicolor"
ART = Path(__file__).resolve().parents[3] / "Platforms/mac/Assets.xcassets/AppIcon.appiconset/icon_512@2x.png"


def shape(side: int) -> Image.Image:
    """A square of that side with round corners, soft at its edge."""
    large = Image.new("L", (side * FINER, side * FINER), 0)
    ImageDraw.Draw(large).rounded_rectangle((0, 0, side * FINER - 1, side * FINER - 1), side * FINER * CORNER, fill=255)
    return large.resize((side, side), Image.Resampling.LANCZOS)


def icon(art: Image.Image, size: int) -> Image.Image:
    """The picture at that size, cut to shape, in the middle of its margin."""
    side = size - 2 * round(size * MARGIN)
    drawn = art.resize((side, side), Image.Resampling.LANCZOS)
    drawn.putalpha(shape(side))
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    canvas.paste(drawn, ((size - side) // 2, (size - side) // 2))
    return canvas


def main() -> None:
    art = Image.open(ART).convert("RGB")
    for size in SIZES:
        icon(art, size).save(HICOLOR / f"{size}x{size}" / "apps" / NAME, optimize=True)


if __name__ == "__main__":
    main()
