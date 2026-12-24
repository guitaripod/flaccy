#!/usr/bin/env python3
"""Sets the type on the pictures of Discover's invented catalogue and writes the covers. Needs Pillow.

    covers.py <pictures> <fonts> [title ...]

<pictures> is what pictures.py drew. The typefaces come from Google Fonts (all under the Open Font License or Apache) and
are kept in <fonts>. "type" in an album's line names a layout below, "ink" the colour of its words, "foot" that of the
artist's name where it needs another, and "paper" that of what stands beside the picture. The covers go into the folder covers
beside this file, with colours.json, which says what colour each is mostly in.
"""
import json
import pathlib
import sys
import urllib.parse
import urllib.request

from PIL import Image, ImageDraw, ImageFilter, ImageFont

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from world import HERE, named, wanted  # noqa: E402

SIDE, OUT = 1200, 900
EDGE = 66
FACES = {
    "grotesk": "ofl/archivo/Archivo[wdth,wght].ttf",
    "black": "ofl/archivoblack/ArchivoBlack-Regular.ttf",
    "tall": "ofl/anton/Anton-Regular.ttf",
    "serif": "ofl/cormorantgaramond/CormorantGaramond[wght].ttf",
    "display": "ofl/dmserifdisplay/DMSerifDisplay-Regular.ttf",
    "wide": "ofl/syne/Syne[wght].ttf",
    "script": "ofl/mrdafoe/MrDafoe-Regular.ttf",
    "groovy": "ofl/shrikhand/Shrikhand-Regular.ttf",
    "round": "ofl/righteous/Righteous-Regular.ttf",
    "typed": "apache/specialelite/SpecialElite-Regular.ttf",
    "blackletter": "ofl/pirataone/PirataOne-Regular.ttf",
    "hand": "ofl/reeniebeanie/ReenieBeanie.ttf",
    "deco": "ofl/limelight/Limelight-Regular.ttf",
    "lines": "ofl/monoton/Monoton-Regular.ttf",
    "mincho": "ofl/zenoldmincho/ZenOldMincho-Bold.ttf",
}


class Sheet:
    """A cover being made: the picture, and the words set on it."""

    def __init__(self, album, picture, fonts):
        self.album, self.fonts = {**album, "title": album["title"].replace("'", "\u2019")}, fonts
        self.image = picture.convert("RGB").resize((SIDE, SIDE), Image.LANCZOS)
        self.ink = album.get("ink", "#ffffff")
        self.foot = album.get("foot", self.ink)
        self.paper = album.get("paper", "#f4f0e6")

    @property
    def draw(self):
        return ImageDraw.Draw(self.image)

    def face(self, name, size, axes=None):
        file = self.fonts / pathlib.PurePosixPath(FACES[name]).name
        if not file.exists():
            address = "https://raw.githubusercontent.com/google/fonts/main/" + urllib.parse.quote(FACES[name])
            file.write_bytes(urllib.request.urlopen(address, timeout=60).read())
        font = ImageFont.truetype(str(file), int(size))
        if axes:
            font.set_variation_by_axes([axes[axis["name"].decode()] for axis in font.get_variation_axes()])
        return font

    def width(self, text, font, apart=0):
        return self.draw.textlength(text, font=font) + apart * max(len(text) - 1, 0)

    def line(self, text, at, font, ink=None, apart=0, centred=False):
        """Writes one line with its capitals' top at `at` and returns how low it reaches."""
        x, y = at
        if centred:
            x -= self.width(text, font, apart) / 2
        top = font.getbbox("H", anchor="ls")[1]
        if apart == 0:
            self.draw.text((x, y - top), text, font=font, fill=ink or self.ink, anchor="ls")
        else:
            for letter in text:
                self.draw.text((x, y - top), letter, font=font, fill=ink or self.ink, anchor="ls")
                x += self.draw.textlength(letter, font=font) + apart
        return y - top

    def broken(self, text, font, width, most):
        """`text` over as few lines as it takes, `None` when that is more than `most`."""
        lines = [""]
        for word in text.split():
            longer = f"{lines[-1]} {word}".strip()
            if self.width(longer, font) <= width or not lines[-1]:
                lines[-1] = longer
            else:
                lines.append(word)
        return lines if len(lines) <= most and all(self.width(line, font) <= width for line in lines) else None

    def largest(self, text, face, room, most, sizes=(320, 30), axes=None, leading=1.0):
        """The biggest type that sets `text` in `room`, and its lines."""
        width, height = room
        for size in range(sizes[0], sizes[1], -4):
            font = self.face(face, size, axes)
            lines = self.broken(text, font, width, most)
            if lines and len(lines) * size * leading <= height:
                return font, lines
        raise SystemExit(f"{self.album['title']}: no size fits")

    def block(self, lines, font, at, leading, centred=False, apart=0):
        x, y = at
        for line in lines:
            low = self.line(line, (x, y), font, centred=centred, apart=apart)
            y += font.size * leading
        return low

    def shade(self, top=0.0, bottom=0.0, reach=0.45, ink=None):
        """Quiets the picture towards an edge, dark under light words and light under dark ones."""
        red, green, blue = Image.new("RGB", (1, 1), ink or self.ink).getpixel((0, 0))
        tone = "black" if 0.3 * red + 0.59 * green + 0.11 * blue > 110 else "white"
        mask = Image.new("L", (1, SIDE))
        for y in range(SIDE):
            from_top, from_bottom = 1 - y / (SIDE * reach), 1 - (SIDE - y) / (SIDE * reach)
            mask.putpixel((0, y), int(255 * max(top * max(from_top, 0) ** 1.4, bottom * max(from_bottom, 0) ** 1.4)))
        self.image.paste(Image.new("RGB", (SIDE, SIDE), tone), (0, 0), mask.resize((SIDE, SIDE)))

    def signed(self, face="grotesk", size=34, axes=None, apart=11):
        """The artist's name alone at the foot, where no title fights the picture."""
        name = self.album["by"] if face != "grotesk" else self.album["by"].upper()
        self.shade(bottom=0.45, reach=0.28, ink=self.foot)
        self.line(name, (SIDE / 2, SIDE - EDGE - 28), self.face(face, size, axes), self.foot, apart=apart, centred=True)

    def turned(self, degrees, write):
        """Lets `write` set its words on a layer of their own, which is laid down at an angle."""
        layer = Sheet.__new__(Sheet)
        layer.album, layer.fonts, layer.ink, layer.paper = self.album, self.fonts, self.ink, self.paper
        layer.image = Image.new("RGBA", (SIDE, SIDE), (0, 0, 0, 0))
        write(layer)
        turned = layer.image.rotate(degrees, Image.BICUBIC, center=(SIDE / 2, SIDE / 3))
        self.image.paste(turned.convert("RGB"), (0, 0), turned.getchannel("A"))


def bare(sheet):
    pass


def quiet(sheet):
    album = sheet.album
    sheet.shade(top=0.45)
    bold, light = sheet.face("grotesk", 46, {"Width": 100, "Weight": 700}), sheet.face("grotesk", 46, {"Width": 100, "Weight": 400})
    lines = [(album["by"], bold)] + [(line, light) for line in sheet.broken(album["title"], light, SIDE - 2 * EDGE, 2)]
    y = EDGE
    for text, font in lines:
        sheet.line(text, (EDGE, y), font)
        y += 58


def serif(sheet, is_low=False):
    album = sheet.album
    sheet.shade(**{"bottom" if is_low else "top": 0.5})
    font, lines = sheet.largest(album["title"], "serif", (SIDE - 2 * EDGE, 330), 2, (190, 60), {"Weight": 600}, 0.92)
    small = sheet.face("grotesk", 32, {"Width": 100, "Weight": 500})
    height = len(lines) * font.size * 0.92 + 46
    y = SIDE - EDGE - height if is_low else EDGE + 20
    low = sheet.block(lines, font, (SIDE / 2, y), 0.92, centred=True)
    if is_low:
        sheet.line(album["by"].upper(), (SIDE / 2, low + font.size * 0.28 + 24), small, apart=9, centred=True)
    else:
        sheet.signed(axes={"Width": 100, "Weight": 600})


def loud(sheet, is_low=True):
    album = sheet.album
    sheet.shade(**{"bottom" if is_low else "top": 0.5}, reach=0.6)
    font, lines = sheet.largest(album["title"].upper(), "tall", (SIDE - 2 * EDGE, 560), 3, (420, 90), None, 1.12)
    cap = -font.getbbox("H", anchor="ls")[1]
    step = cap * 1.1
    small = sheet.face("grotesk", 40, {"Width": 100, "Weight": 700})
    height = step * len(lines) - cap * 0.1
    y = SIDE - EDGE - height if is_low else EDGE + 70
    sheet.line(album["by"].upper(), (EDGE, y - 62), small, apart=4)
    for line in lines:
        sheet.line(line, (EDGE, y), font)
        y += step


def stack(sheet):
    album = sheet.album
    small = {"a", "of", "the", "to", "on", "in", "with", "&", "at", "no"}
    words, lines = album["title"].upper().split(), []
    for word in words:
        if lines and lines[-1].lower().split()[-1] in small:
            lines[-1] += f" {word}"
        else:
            lines.append(word)
    font = next(font for font in (sheet.face("black", size) for size in range(300, 60, -4)) if max(sheet.width(line, font) for line in lines) <= SIDE - 2 * EDGE and len(lines) * font.size * 0.86 <= SIDE * 0.72)
    y = EDGE
    for line in lines:
        sheet.line(line, (EDGE, y), font)
        y += font.size * 0.84
    sheet.line(album["by"], (EDGE, SIDE - EDGE - 34), sheet.face("grotesk", 46, {"Width": 100, "Weight": 700}), sheet.foot)


def band(sheet):
    album, height = sheet.album, int(SIDE * 0.3)
    picture = sheet.image.crop((0, int(SIDE * 0.15), SIDE, SIDE - int(SIDE * 0.15)))
    sheet.image.paste(sheet.paper, (0, 0, SIDE, height))
    sheet.image.paste(picture, (0, height))
    small = sheet.face("grotesk", 54, {"Width": 88, "Weight": 400})
    font, lines = sheet.largest(album["title"], "grotesk", (SIDE - 2 * EDGE, height - 2 * EDGE - 62), 2, (170, 60), {"Width": 78, "Weight": 850}, 0.95)
    sheet.line(album["by"].lower(), (EDGE, EDGE - 8), small)
    sheet.block(lines, font, (EDGE, EDGE + 70), 0.95)


def frame(sheet):
    album = sheet.album
    picture = sheet.image.resize((880, 880), Image.LANCZOS)
    sheet.image.paste(sheet.paper, (0, 0, SIDE, SIDE))
    sheet.image.paste(picture, ((SIDE - 880) // 2, SIDE - 880 - 80))
    font, lines = sheet.largest(album["title"], "display", (SIDE - 2 * EDGE, 90), 1, (84, 36))
    low = sheet.block(lines, font, (SIDE / 2, 74), 1, centred=True)
    sheet.line(album["by"].upper(), (SIDE / 2, low + 38), sheet.face("grotesk", 28, {"Width": 100, "Weight": 500}), apart=7, centred=True)


def wide(sheet):
    album = sheet.album
    sheet.shade(top=0.4)
    font, lines = sheet.largest(album["title"].upper(), "wide", (SIDE - 2 * EDGE, 300), 2, (220, 56), {"Weight": 800})
    sheet.block(lines, font, (SIDE / 2, EDGE + 14), 0.98, centred=True)
    sheet.signed(axes={"Width": 115, "Weight": 600}, apart=13)


def script(sheet):
    album = sheet.album
    sheet.shade(top=0.45, reach=0.6)

    def write(layer):
        font, lines = layer.largest(album["title"], "script", (SIDE - 190, 340), 2, (300, 90), None, 0.86)
        layer.block(lines, font, (SIDE / 2, 96), 0.86, centred=True)

    sheet.turned(5, write)
    sheet.signed(size=40, axes={"Width": 110, "Weight": 700}, apart=10)


def groovy(sheet):
    album = sheet.album
    sheet.shade(top=0.35, reach=0.55)
    font, lines = sheet.largest(album["title"], "groovy", (SIDE - 2 * EDGE, 470), 3, (260, 80), None, 0.92)
    sheet.block(lines, font, (SIDE / 2, EDGE + 10), 0.92, centred=True)
    if album["title"] != album["by"]:
        sheet.signed("round", 54, apart=0)


def typed(sheet):
    album = sheet.album
    font = sheet.face("typed", 46)
    lines = [album["by"].lower(), album["title"].lower()]
    sheet.shade(bottom=0.55)
    y = SIDE - EDGE - 96
    for line in lines:
        sheet.line(line, (EDGE, y), font)
        y += 62


def blackletter(sheet):
    album = sheet.album
    sheet.shade(top=0.4, bottom=0.45)
    font, lines = sheet.largest(album["by"], "blackletter", (SIDE - 2 * EDGE, 340), 2, (300, 90), None, 0.9)
    sheet.block(lines, font, (SIDE / 2, EDGE), 0.9, centred=True)
    sheet.line(album["title"], (SIDE / 2, SIDE - EDGE - 48), sheet.face("blackletter", 74), centred=True)


def hand(sheet):
    album = sheet.album
    sheet.shade(top=0.3)

    def write(layer):
        font, lines = layer.largest(album["title"], "hand", (SIDE - 200, 420), 2, (300, 110), None, 0.74)
        low = layer.block(lines, font, (EDGE + 20, 110), 0.74)
        layer.line(album["by"], (EDGE + 30, low + 50), layer.face("hand", 92))

    sheet.turned(3, write)


def deco(sheet):
    album = sheet.album
    sheet.shade(top=0.5)
    font, lines = sheet.largest(album["title"], "deco", (SIDE - 2 * EDGE, 280), 2, (170, 60), None, 1.0)
    y = EDGE + 30
    sheet.draw.line((EDGE, y - 28, SIDE - EDGE, y - 28), fill=sheet.ink, width=4)
    low = sheet.block(lines, font, (SIDE / 2, y + 6), 1.0, centred=True)
    sheet.draw.line((EDGE, low + 36, SIDE - EDGE, low + 36), fill=sheet.ink, width=4)
    sheet.signed(size=40, axes={"Width": 90, "Weight": 500}, apart=14)


def lines(sheet):
    album = sheet.album
    sheet.shade(top=0.6)
    font, found = sheet.largest(album["title"].upper(), "lines", (SIDE - 2 * EDGE, 330), 2, (190, 56), None, 1.05)
    glow = Image.new("RGBA", (SIDE, SIDE), (0, 0, 0, 0))
    layer = Sheet.__new__(Sheet)
    layer.album, layer.fonts, layer.ink, layer.image = album, sheet.fonts, sheet.ink, glow
    layer.block(found, font, (SIDE / 2, EDGE + 10), 1.05, centred=True)
    soft = glow.filter(ImageFilter.GaussianBlur(18))
    sheet.image.paste(soft.convert("RGB"), (0, 0), soft.getchannel("A"))
    sheet.image.paste(glow.convert("RGB"), (0, 0), glow.getchannel("A"))
    sheet.signed(size=38, axes={"Width": 120, "Weight": 700}, apart=14)


def obi(sheet):
    """A Japanese pressing with its paper strip."""
    album, strip = sheet.album, 232
    sheet.image.paste(sheet.paper, (0, 0, strip, SIDE))
    big, small = sheet.face("mincho", 104), sheet.face("mincho", 48)
    standing = {"\u30fc": 90}
    y = 74
    for letter in album["obi"][0]:
        size = 104
        sheet_letter(sheet, letter, (strip / 2 + 22, y), big, standing.get(letter))
        y += size * 1.04
    y = SIDE - 66 - 52 * len(album["obi"][1])
    for letter in album["obi"][1]:
        sheet_letter(sheet, letter, (52, y), small, standing.get(letter))
        y += 52


def sheet_letter(sheet, letter, at, font, turn):
    """One letter of a column, the long vowel mark standing up."""
    if not turn:
        sheet.draw.text(at, letter, font=font, fill=sheet.ink, anchor="mt")
        return
    side = int(font.size * 1.2)
    tile = Image.new("L", (side, side), 0)
    ImageDraw.Draw(tile).text((side / 2, side / 2), letter, font=font, fill=255, anchor="mm")
    tile = tile.rotate(-turn, Image.BICUBIC)
    sheet.image.paste(sheet.ink, (int(at[0] - side / 2), int(at[1] - side * 0.1)), tile)


LAYOUTS = {
    "bare": bare, "quiet": quiet, "serif": serif, "serif-low": lambda sheet: serif(sheet, True),
    "loud": loud, "loud-top": lambda sheet: loud(sheet, False), "stack": stack, "band": band, "frame": frame, "wide": wide, "script": script,
    "groovy": groovy, "typed": typed, "black": blackletter, "hand": hand, "deco": deco, "lines": lines, "obi": obi,
}


def mostly(cover):
    """The colour a cover is mostly in, found as the apps find it (`dominant_color` in linux/shared/src/dominant.rs)."""
    points = [cover.getpixel((x * cover.width // 24, y * cover.height // 24)) for y in range(24) for x in range(24)]
    centres = [points[i * len(points) // 4] for i in range(4)]
    for _ in range(6):
        groups = [[] for _ in centres]
        for point in points:
            apart = [sum((a - b) ** 2 for a, b in zip(point, centre)) for centre in centres]
            groups[apart.index(min(apart))].append(point)
        centres = [[sum(part) / len(group) for part in zip(*group)] if group else centre for group, centre in zip(groups, centres)]
    most = max(range(4), key=lambda i: (len(groups[i]), i))
    return "%02x%02x%02x" % tuple(int(part + 0.5) for part in centres[most])


def main():
    pictures, fonts, titles = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3:]
    covers = HERE / "covers"
    covers.mkdir(exist_ok=True)
    fonts.mkdir(parents=True, exist_ok=True)
    made = 0
    for album in wanted(lambda album: "picture" in album and (not titles or album["title"] in titles)):
        picture = pictures / f"{named(album)}.png"
        if not picture.exists():
            print("no picture yet:", album["title"])
            continue
        sheet = Sheet(album, Image.open(picture), fonts)
        LAYOUTS[album.get("type", "bare")](sheet)
        sheet.image.resize((OUT, OUT), Image.LANCZOS).save(covers / f"{named(album)}.jpg", quality=84, optimize=True, progressive=True)
        made += 1
    colours = {file.stem: mostly(Image.open(file).convert("RGB")) for file in sorted(covers.glob("*.jpg"))}
    (covers / "colours.json").write_text(json.dumps(colours, indent=2) + "\n")
    print(made, "covers made,", len(colours), "in all")


if __name__ == "__main__":
    main()
