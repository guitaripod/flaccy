"""Reads the invented artists and albums of library.json (whose music the demo library has) and world.json."""
import json
import pathlib
import re
import unicodedata

HERE = pathlib.Path(__file__).resolve().parent


def artists():
    """Every artist, the ones of the demo library first; each album knows its artist by "by"."""
    everyone = [artist for file in ("library.json", "world.json") for artist in json.loads((HERE / file).read_text())]
    for artist in everyone:
        for album in artist["albums"]:
            album["by"] = artist["name"]
    return everyone


def wanted(fits):
    return [album for artist in artists() for album in artist["albums"] if fits(album)]


def named(album):
    """What the album's files are called: "slow-thunder"."""
    plain = unicodedata.normalize("NFKD", album["title"]).encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z0-9]+", "-", plain.replace("'", "")).strip("-")
