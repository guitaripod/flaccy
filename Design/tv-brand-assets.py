#!/usr/bin/env python3
"""Draws the Apple TV app's layered icon and Top Shelf pictures into its asset catalog, from the shapes of AppIconGenerator.swift.

Run from anywhere: python3 Design/tv-brand-assets.py
"""
import json
import math
import pathlib

import cairo

CATALOG = pathlib.Path(__file__).resolve().parent.parent / "Platforms/tv/Resources/Assets.xcassets"
BRAND = CATALOG / "App Icon & Top Shelf Image.brandassets"
AMBER, CORAL, GLOW = (0xFF, 0xC2, 0x4A), (0xFF, 0x4D, 0x6D), (0xFF, 0x7A, 0x3C)
TOP, BOTTOM = (0x23, 0x24, 0x2C), (0x0C, 0x0D, 0x12)
INFO = {"author": "xcode", "version": 1}
STROKE = 82
BAR = 548
TICKS = [(638, 120), (758, 252), (878, 60)]
CENTRE = (522 + 58, 499)


def part(color):
    return [value / 255 for value in color]


def canvas(width, height):
    surface = cairo.ImageSurface(cairo.FORMAT_ARGB32, width, height)
    return surface, cairo.Context(surface)


def ground(context, width, height, centre=(0.5, 0.5), strength=0.24):
    """The dark ground of the icon with its warm light, over the whole picture."""
    shade = cairo.LinearGradient(0, 0, 0, height)
    shade.add_color_stop_rgb(0, *part(TOP))
    shade.add_color_stop_rgb(1, *part(BOTTOM))
    context.set_source(shade)
    context.paint()
    x, y = width * centre[0], height * centre[1]
    light = cairo.RadialGradient(x, y, 0, x, y, max(width, height) * 0.62)
    light.add_color_stop_rgba(0, *part(GLOW), strength)
    light.add_color_stop_rgba(1, *part(GLOW), 0)
    context.set_source(light)
    context.paint()


def warm():
    """The icon's gradient, in its own 1024 point space, so every layer continues the same one."""
    gradient = cairo.LinearGradient(380, 160, 660, 880)
    gradient.add_color_stop_rgb(0, *part(AMBER))
    gradient.add_color_stop_rgb(1, *part(CORAL))
    return gradient


def place(context, x, y, scale):
    """Moves into the icon's space, with the middle of the mark at `x`, `y`."""
    context.translate(x, y)
    context.scale(scale, scale)
    context.translate(-CENTRE[0], -CENTRE[1])
    context.set_line_width(STROKE)
    context.set_line_cap(cairo.LINE_CAP_ROUND)
    context.set_source(warm())


def letter(context):
    context.move_to(392, 812)
    context.line_to(392, 318)
    context.arc(392 + 132, 318, 132, math.pi, math.pi * 1.5)
    context.stroke()
    context.move_to(282, BAR)
    context.line_to(522, BAR)
    context.stroke()


def ticks(context):
    for x, height in TICKS:
        context.move_to(x, BAR - height / 2)
        context.line_to(x, BAR + height / 2)
        context.stroke()


def wave(context, width, height, middle, alpha):
    """A long wave of thin bars across the picture, fading towards the middle where the mark stands."""
    step, line = height / 24, height / 60
    context.set_line_cap(cairo.LINE_CAP_ROUND)
    context.set_line_width(line)
    count = int(width / step) + 1
    for index in range(count):
        x = index * step
        away = abs(x - width / 2) / (width / 2)
        swing = abs(math.sin(index * 0.42) * math.cos(index * 0.17 + 0.8)) * 0.8 + 0.2 * abs(math.sin(index * 1.31))
        tall = height * (0.05 + 0.34 * swing * (0.35 + 0.65 * away))
        share = x / width
        color = [a + (b - a) * share for a, b in zip(part(AMBER), part(CORAL))]
        context.set_source_rgba(*color, alpha * max(0, min(1, (away - 0.24) / 0.3)))
        context.move_to(x, middle - tall / 2)
        context.line_to(x, middle + tall / 2)
        context.stroke()


def write(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2) + "\n")


def save(surface, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    surface.write_to_png(str(path))


def images(folder, names):
    listed = [{"filename": name, "idiom": "tv", "scale": scale} for name, scale in names]
    write(folder / "Contents.json", {"images": listed, "info": INFO})


def icon(name, width, height, scales):
    stack = BRAND / f"{name}.imagestack"
    layers = ["Front", "Middle", "Back"]
    write(stack / "Contents.json", {"info": INFO, "layers": [{"filename": f"{layer}.imagestacklayer"} for layer in layers]})
    for layer in layers:
        folder = stack / f"{layer}.imagestacklayer"
        write(folder / "Contents.json", {"info": INFO})
        names = []
        for scale in scales:
            surface, context = canvas(width * scale, height * scale)
            if layer == "Back":
                ground(context, width * scale, height * scale)
            else:
                place(context, width * scale / 2, height * scale / 2, height * scale / 1024 * 0.84)
                (letter if layer == "Front" else ticks)(context)
            file = f"{layer.lower()}@{scale}x.png"
            save(surface, folder / "Content.imageset" / file)
            names.append((file, f"{scale}x"))
        images(folder / "Content.imageset", names)


def shelf(name, width, height):
    folder = BRAND / f"{name}.imageset"
    names = []
    for scale in (1, 2):
        w, h = width * scale, height * scale
        surface, context = canvas(w, h)
        ground(context, w, h, strength=0.30)
        wave(context, w, h, h * 0.5, 0.75)
        place(context, w / 2, h / 2, h / 1024 * 0.86)
        letter(context)
        ticks(context)
        file = f"top-shelf-{width}x{height}@{scale}x.png"
        save(surface, folder / file)
        names.append((file, f"{scale}x"))
    images(folder, names)


def color(name, value):
    red, green, blue = value
    components = {"alpha": "1.000", "red": f"0x{red:02X}", "green": f"0x{green:02X}", "blue": f"0x{blue:02X}"}
    entry = {"color": {"color-space": "srgb", "components": components}, "idiom": "universal"}
    write(CATALOG / f"{name}.colorset/Contents.json", {"colors": [entry], "info": INFO})


def main():
    write(CATALOG / "Contents.json", {"info": INFO})
    assets = [
        ("App Icon - Large.imagestack", "primary-app-icon", "1280x768"),
        ("App Icon - Small.imagestack", "primary-app-icon", "400x240"),
        ("Top Shelf Image.imageset", "top-shelf-image", "1920x720"),
        ("Top Shelf Image Wide.imageset", "top-shelf-image-wide", "2320x720"),
    ]
    listed = [{"filename": file, "idiom": "tv", "role": role, "size": size} for file, role, size in assets]
    write(BRAND / "Contents.json", {"assets": listed, "info": INFO})
    icon("App Icon - Large", 1280, 768, [1])
    icon("App Icon - Small", 400, 240, [1, 2])
    shelf("Top Shelf Image", 1920, 720)
    shelf("Top Shelf Image Wide", 2320, 720)
    color("AccentColor", (0xFF, 0x6B, 0x5E))
    color("LaunchBackground", (0x09, 0x09, 0x0E))


if __name__ == "__main__":
    main()
