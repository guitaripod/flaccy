#!/usr/bin/env python3
"""Every string the compiler extracts must be in the catalog, in every locale.

Xcode records each `String(localized:)` key it compiles in a `.stringsdata`
file beside the object code. A key the catalog does not carry — including one
that differs only in how its format specifiers are spelled, such as a
hand-written `%1$lld` where the compiler emits `%lld` — silently renders in
English for every locale. This compares the two and names the gaps.

Runs on the Mac after `scripts/build-mac.sh` has built into `build/dd-*`; the
watch app keeps its own catalog, which `--watch` checks against the watch
target's build (its own sources plus the shared copy files), and so does the
widget extension, which `--widgets` checks against everything under
`Platforms/widgets`. Only the newest record per
source file and target counts, because every architecture and SDK an earlier
build compiled for keeps its stale copy, and a record whose source is gone is
ignored. Exits non-zero only with
`--strict`, so a build can report gaps without failing on them; `--unused`
also lists catalog entries no compiled code asks for any more.

It also names the Arabic texts that would be set in the wrong order: the system
takes a line's direction from its first letter, so one that begins with a Latin
word or with an argument needs a right-to-left mark (U+200F) in front. And it
names the sentences that count a year: a number takes the thousands separator,
so the notice in December once said "Your 2,026 Year in Music is here".

Usage: python3 scripts/check-strings.py [--strict] [--unused] [--watch | --widgets] build/dd-ios build/dd-mac build/dd-tv
"""
import json
import pathlib
import plistlib
import re
import sys
import unicodedata

ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOG = ROOT / "Resources" / "Localizable.xcstrings"
SOURCE_DIRS = (
    str(ROOT / "App") + "/",
    str(ROOT / "Features") + "/",
    str(ROOT / "Platforms" / "mac") + "/",
    str(ROOT / "Platforms" / "tv") + "/",
    str(ROOT / "Platforms" / "widgets" / "Shared") + "/",
)
WATCH_CATALOG = ROOT / "Platforms" / "watch" / "Localizable.xcstrings"
WATCH_SOURCES = (
    str(ROOT / "Platforms" / "watch") + "/",
    str(ROOT / "Features" / "Library" / "LibraryLoadPhaseCopy.swift"),
    str(ROOT / "Features" / "Enrichment" / "EnrichmentJobCopy.swift"),
    str(ROOT / "Features" / "Debut" / "LibraryDebutCopy.swift"),
)

WIDGETS_CATALOG = ROOT / "Platforms" / "widgets" / "Extension" / "Localizable.xcstrings"
WIDGETS_SOURCES = (str(ROOT / "Platforms" / "widgets") + "/",)
WIDGETS_TARGET = "flaccyWidgets.build"

ARGUMENT = re.compile(r"%(?:\d+\$)?(?:(@)|arg|[\d.]*l*[dfu])")
SUBSTITUTION = re.compile(r"%(?:\d+\$)?#@(\w+)@")
SAVED_NAMES = ("%@ (Advanced)", "%@ (Simple)")
SPECIFIER = re.compile(r"(%(?:\d+\$)?(?:@|l*[dfu]))")
INTERPOLATION = re.compile(r"\\\(((?:[^()]|\([^()]*\))*)\)")
LITERAL = re.compile(r'localized: *"((?:\\\((?:[^()]|\([^()]*\))*\)|\\.|[^"\\\n])*)"')
YEAR = re.compile(r"(?:^|\.)\w*year$", re.I)


def extracted_keys(build_dirs, source_dirs=SOURCE_DIRS, target=None):
    newest = {}
    for build_dir in build_dirs:
        for path in pathlib.Path(build_dir).rglob("*.stringsdata"):
            raw = path.read_bytes()
            try:
                data = json.loads(raw)
            except ValueError:
                data = plistlib.loads(raw)
            source = data.get("source", "")
            if not source.startswith(source_dirs) or not pathlib.Path(source).exists():
                continue
            if target is not None and target not in path.parts:
                continue
            if target is None and WIDGETS_TARGET in path.parts:
                continue
            slot = (source, path.parents[2].name)
            mtime = path.stat().st_mtime
            if slot not in newest or mtime > newest[slot][0]:
                newest[slot] = (mtime, data)
    keys = {}
    for (source, _), (_, data) in newest.items():
        for entry in data.get("tables", {}).get("Localizable", []):
            keys.setdefault(entry["key"], set()).add(source[len(str(ROOT)) + 1:])
    return keys


def is_translated(localization):
    unit = localization.get("stringUnit")
    if unit is not None:
        return unit.get("state") == "translated"
    variations = localization.get("variations", {})
    units = [v.get("stringUnit", {}) for kind in variations.values() for v in kind.values()]
    substitutions = localization.get("substitutions", {})
    for substitution in substitutions.values():
        for kind in substitution.get("variations", {}).values():
            units.extend(v.get("stringUnit", {}) for v in kind.values())
    return bool(units) and all(u.get("state") == "translated" for u in units)


def texts(localization):
    """Every text of a localization as a reader gets it, an argument of words standing in as a Latin letter."""
    unit = localization.get("stringUnit")
    if unit is None:
        return [t for kind in localization.get("variations", {}).values() for v in kind.values() for t in texts(v)]
    parts = {
        name: next(iter(texts({"variations": substitution.get("variations", {})})), "")
        for name, substitution in localization.get("substitutions", {}).items()
    }
    whole = SUBSTITUTION.sub(lambda match: parts.get(match[1], ""), unit["value"])
    return [ARGUMENT.sub(lambda match: "X" if match[1] else "0", whole)]


def reads_backwards(text):
    """Whether a text with Arabic in it takes the direction of a Latin first letter."""
    strong = [c for c in map(unicodedata.bidirectional, text) if c in ("L", "R", "AL")]
    return "AL" in strong and strong[0] == "L"


def counted_years(keys):
    """The compiled sentences that put a year in as a number, found by laying each key beside the literal it came from."""
    literals = {}
    counted = set()
    for key, sources in keys.items():
        parts = SPECIFIER.split(key)
        for source in sources if "%lld" in key else ():
            if source not in literals:
                literals[source] = LITERAL.findall((ROOT / source).read_text(encoding="utf-8"))
            for spelled in map(INTERPOLATION.split, literals[source]):
                if spelled[::2] == parts[::2] and any(
                    specifier.endswith("lld") and YEAR.search(name) for name, specifier in zip(spelled[1::2], parts[1::2])
                ):
                    counted.add(key)
    return sorted(counted)


def main():
    flags = {a for a in sys.argv[1:] if a.startswith("--")}
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    strict = "--strict" in flags
    if not args:
        sys.exit(__doc__)
    if "--watch" in flags:
        keys = extracted_keys(args, WATCH_SOURCES)
        catalog_path = WATCH_CATALOG
    elif "--widgets" in flags:
        keys = extracted_keys(args, WIDGETS_SOURCES, WIDGETS_TARGET)
        catalog_path = WIDGETS_CATALOG
    else:
        keys = extracted_keys(args)
        catalog_path = CATALOG
    catalog = json.loads(catalog_path.read_text(encoding="utf-8"))["strings"]
    reference = json.loads(CATALOG.read_text(encoding="utf-8"))["strings"] if "--widgets" in flags else catalog
    locales = sorted({l for entry in reference.values() for l in entry.get("localizations", {})} - {"en"})

    missing = sorted(k for k in keys if k not in catalog)
    incomplete = {}
    for key in sorted(k for k in keys if k in catalog):
        entry = catalog[key]
        if entry.get("shouldTranslate") is False:
            continue
        localizations = entry.get("localizations", {})
        gaps = [l for l in locales if l not in localizations or not is_translated(localizations[l])]
        if gaps:
            incomplete[key] = gaps

    backwards = sorted(
        k for k, entry in catalog.items()
        if k not in SAVED_NAMES and any(map(reads_backwards, texts(entry.get("localizations", {}).get("ar", {}))))
    )
    years = counted_years(keys)
    unused = sorted(k for k in catalog if k not in keys)
    print(f"check-strings: {len(keys)} keys compiled, {len(missing)} missing from the catalog, "
          f"{len(incomplete)} not translated into every locale ({', '.join(locales)}), "
          f"{len(backwards)} read in the wrong order in Arabic, {len(years)} count a year, {len(unused)} catalog entries unused")
    for key in missing:
        print(f"  MISSING    {key!r}  ({', '.join(sorted(keys[key]))})")
    for key, gaps in incomplete.items():
        print(f"  INCOMPLETE {key!r}  lacks {', '.join(gaps)}")
    for key in backwards:
        print(f"  ORDER      {key!r}  needs U+200F in front in ar")
    for key in years:
        print(f"  YEAR       {key!r}  takes year.asYear(), a number would read 2,026")
    if "--unused" in flags:
        for key in unused:
            print(f"  UNUSED     {key!r}")
    if strict and (missing or incomplete or backwards or years):
        sys.exit(1)


if __name__ == "__main__":
    main()
