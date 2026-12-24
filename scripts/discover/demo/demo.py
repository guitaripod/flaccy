#!/usr/bin/env python3
"""Writes Discover's files for an invented world, so nothing in a test or a picture of the app is anybody's real record.

    demo.py <folder> [--today 2026-12-24]

<folder> gets what flaccy-discover writes (catalog.bin, feed.bin, charts/, albums/) and the answers Apple's lookups would
give (apple/). Dates count from today: what is new stays new and what turns fifty this week always does. The rest is the same
every time. serve.py --demo writes it to a folder of its own and serves it with the covers. An album of stories.json tells its
story in other languages too: <folder>/<language>/albums/ holds the shard it is in, for pictures in those languages.
"""
import argparse
import datetime
import gzip
import hashlib
import json
import pathlib
import random
import sys
import uuid

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from world import HERE, artists, named  # noqa: E402

WORDS = json.loads((HERE / "words.json").read_text())
HEROES = json.loads((HERE / "heroes.json").read_text())
STORIES = json.loads((HERE / "stories.json").read_text())
COUNTRIES = ("ae ar at au be bg br ca ch cl co cz de dk ee eg es fi fr gb gr hk hu id ie il in is it jp kr mx my nl no nz ph pl pt ro ru sa se sg th tr tw "
             "ua us vn za").split()
FAMILIES = {
    "rock": ["Progressive Rock", "Art Rock", "Psychedelic Rock", "Garage Rock", "Country Rock", "Roots Rock", "Hard Rock", "Krautrock", "Rock and Roll", "Rockabilly", "Folk Rock"],
    "alternative": ["Post-Rock", "Experimental Rock", "Indie Pop", "Indie Rock", "Dream Pop", "Shoegaze", "Alternative Rock", "Post-Punk", "New Wave", "Gothic Rock", "Jangle Pop", "Britpop", "Grunge", "Chamber Pop"],
    "pop": ["Pop", "Synth-Pop", "Electropop", "Dance-Pop", "City Pop", "K-Pop", "Traditional Pop"],
    "electronic": ["Ambient", "Electronic", "Ambient Techno", "IDM", "Techno", "Folktronica", "Ambient Pop", "Drone", "Trip Hop", "Downtempo", "Berlin School", "House", "Italo Disco", "Synthwave"],
    "soul": ["Soul", "R&B", "Gospel", "Neo Soul", "Alternative R&B", "Funk", "Disco"],
    "hiphop": ["Hip-Hop", "Jazz Rap", "Boom Bap", "Alternative Hip-Hop"],
    "jazz": ["Jazz", "Spiritual Jazz", "Modal Jazz", "Hard Bop", "Cool Jazz", "Latin Jazz", "Vocal Jazz"],
    "folk": ["Folk", "Indie Folk", "Singer-Songwriter", "Celtic", "Americana", "Traditional Folk"],
    "classical": ["Classical", "Contemporary Classical", "Modern Classical", "Minimalism", "Chamber Music"],
    "metal": ["Heavy Metal", "Doom Metal", "Stoner Rock", "Black Metal", "Post-Metal"],
    "punk": ["Punk Rock"], "country": ["Country"], "blues": ["Blues", "Electric Blues"], "latin": ["Cumbia", "Latin", "Bossa Nova", "MPB"],
    "reggae": ["Roots Reggae", "Dub"], "world": ["Afrobeat", "Highlife", "Afrobeats"], "soundtrack": ["Film Score"],
}
FAMILY = {genre: family for family, genres in FAMILIES.items() for genre in genres}
CLOSEST = [99, 93, 86, 80, 74, 67, 61, 55, 48, 42]
NORDIC = {"Tromsø", "Bergen", "Reykjavík", "Umeå", "Aarhus", "Tampere", "Gothenburg", "Trondheim", "Uppsala", "Malmö", "Oslo"}


def dice(*what):
    return random.Random(hashlib.sha256("|".join(map(str, what)).encode()).digest())


def dated(album, today):
    """When it came out: so many days from now, on a round birthday this week, or some day of its year."""
    chance = dice("date", album["title"])
    if "days" in album:
        return today + datetime.timedelta(days=album["days"])
    if "born" in album:
        near = today + datetime.timedelta(days=chance.randint(-3, 3))
        return near.replace(year=near.year - album["born"], day=min(near.day, 28 if near.month == 2 else near.day))
    day = datetime.date(album["year"], 1, 1) + datetime.timedelta(days=chance.randint(20, 330))
    return day + datetime.timedelta(days=30) if abs((day.replace(year=today.year, day=min(day.day, 28)) - today).days) < 5 else day


class World:
    def __init__(self, today):
        self.today = today
        self.artists = artists()
        self.place = {artist["name"]: place for place, artist in enumerate(self.artists)}
        self.albums = sorted((album for artist in self.artists for album in artist["albums"]), key=lambda album: (-album["known"], album["title"]))
        colours = json.loads((HERE / "covers" / "colours.json").read_text())
        for number, album in enumerate(self.albums):
            album.update(id=f"x{hashlib.sha256(named(album).encode()).hexdigest()[:16]}", apple=1_990_000_001 + number, date=dated(album, today),
                         artist=self.artists[self.place[album["by"]]], colour=colours.get(named(album), "3a3f47"))
            album["genres"] = album.get("genres", album["artist"]["genres"])
        self.names = sorted({genre for artist in self.artists for genre in artist["genres"]})
        self.prizes = self.given()
        songs = {}
        for album in sorted(self.albums, key=lambda album: album["date"]):
            album["tracks"] = self.songs(album, songs.setdefault(album["by"], set()))

    def is_out(self, album):
        return album["date"] <= self.today

    def given(self):
        """The prizes and who won them, the way such lists fall: one album a year, or the best of a kind."""
        judged = [album for album in self.albums if album.get("score", 0) >= 80 and self.is_out(album)]

        def yearly(albums, worth, since, back=0):
            years = {}
            for album in sorted(albums, key=worth, reverse=True):
                if album["date"].year >= since:
                    years.setdefault(album["date"].year, []).append(album)
            return [found[back] for year, found in sorted(years.items(), reverse=True) if len(found) > back]

        family = lambda name: [album for album in judged if any(FAMILY[genre] == name for genre in album["genres"])]
        best, loved = (lambda album: (album["score"], album["known"])), (lambda album: (album["known"], album["score"]))
        hundred = sorted(judged, key=lambda album: -(album["score"] + album["known"] / 8))[:60]
        return [
            ("lantern", "", "The Lantern Prize", "Album of the Year", yearly(judged, best, 1990)),
            ("stylus", "", "Golden Stylus Awards", "Album of the Year", yearly(judged, loved, 1957)),
            ("wavelength", "", "The Wavelength 100", "The 100 Greatest Albums", hundred),
            ("needle", "", "Needle & Groove Album of the Year", "Albums of the Year", yearly(judged, best, 1970, back=1)),
            ("nordic", "", "Nordic Sound Prize", "Album of the Year", [album for album in judged if album["artist"]["from"] in NORDIC]),
            ("jazzcircle", "jazz", "Jazz Circle Record of the Year", "Record of the Year", family("jazz")),
            ("fathom", "electronic", "Fathom Album of the Year", "Album of the Year", family("electronic")),
            ("hearth", "folk", "Hearth Folk Awards", "Album of the Year", family("folk")),
        ]

    def songs(self, album, used):
        """The songs: those written down for it, those of the demo library, or a hand from the names of its kind."""
        hero = HEROES.get(album["title"])
        if hero:
            return [{"number": at + 1, "title": title, "seconds": seconds} for at, (title, seconds) in enumerate(hero["tracks"])]
        if album.get("tracks"):
            return [{"number": at + 1, "title": title, "seconds": seconds} for at, (title, seconds) in enumerate(album["tracks"])]
        chance = dice("songs", album["title"])
        mood = {"MPB": "brazil", "Ambient": "ambient", "Minimalism": "ambient", "Krautrock": "electronic"}.get(album["genres"][-1]) or WORDS["moods"][FAMILY[album["genres"][0]]]
        mood = "ambient" if "Ambient" in album["genres"] else mood
        many = {"e": 5}.get(album.get("kind", "a")) or chance.randint(8, 12)
        bank = [song for song in WORDS["songs"][mood] if song not in used]
        bank = bank if len(bank) >= many else list(WORDS["songs"][mood])
        if mood == "classical":
            titles = WORDS["songs"][mood][:many]
        else:
            chance.shuffle(bank)
            titles = bank[:many]
            if chance.random() < 0.6 and album["title"] not in titles and mood not in ("score", "brazil") and len(titles) > 3:
                titles[chance.randint(0, 3)] = album["title"]
        used.update(titles)
        low, high = {"jazz": (240, 560), "metal": (330, 820), "punk": (84, 168), "ambient": (210, 520), "band": (170, 340)}.get(mood, (175, 330))
        return [{"number": at + 1, "title": title, "seconds": chance.randint(low, high)} for at, title in enumerate(titles)]

    def people(self, artist):
        """The members of a band or the players behind a singer, the same on every record of theirs."""
        chance = dice("people", artist["name"])
        family = FAMILY[artist["genres"][0]]
        kind = {"electronic": "electronic", "jazz": "jazz", "classical": "classical", "hiphop": "hiphop"}.get(family, "solo" if artist.get("solo") else "band")
        roles = WORDS["roles"][kind]
        names = [f"{first} {last}" for first, last in zip(chance.sample(WORDS["first"], len(roles)), chance.sample(WORDS["last"], len(roles)))]
        if artist.get("solo"):
            names[0] = artist["name"]
        return [{"name": name, "did": did, "part": "player"} for name, did in zip(names, roles)]

    def details(self, album):
        """Everything the album's page shows."""
        chance, artist, hero = dice("details", album["title"]), album["artist"], HEROES.get(album["title"], {})
        players = [{"name": name, "did": did, "part": part} for name, did, part in hero["people"]] if hero else self.people(artist)
        desk = [f"{first} {last}" for first, last in zip(chance.sample(WORDS["first"], 5), chance.sample(WORDS["last"], 5))]
        if not hero:
            players += [{"name": name, "did": did, "part": "desk"} for name, did in zip(desk, WORDS["desk"])]
        members = [person["name"] for person in players if person["part"] == "player"]
        tracks = [dict(track) for track in album["tracks"]]
        for track in tracks:
            track["writers"] = members[:1] if artist.get("solo") and chance.random() < 0.7 else sorted(chance.sample(members, min(len(members), chance.randint(1, 2))))
            if track["title"] in hero.get("guests", {}):
                track["credit"] = hero["guests"][track["title"]]
        found = {
            "article": f"{album['title']} (album)", "tracks": tracks, "people": players, "about": album["about"], "labels": [hero.get("label") or chance.choice(WORDS["labels"])],
            "producers": hero.get("producers") or desk[:1], "studios": hero.get("studios") or [chance.choice(WORDS["studios"])],
            "seconds": sum(track["seconds"] for track in tracks), "editions": max(1, album["known"] // 4 + chance.randint(0, 9)),
            "stores": [{"store": "bandcamp", "url": f"https://example.com/{named(album)}"}],
        }
        if not self.is_out(album):
            return {key: value for key, value in found.items() if key in ("article", "about", "labels", "producers", "tracks")} | {"tracks": tracks[:3]}
        found["recorded"] = hero.get("recorded") or f"{chance.choice(['January', 'March', 'May'])} \u2013 {chance.choice(['June', 'August', 'October'])} {album['date'].year - (album['date'].month < 8)}"
        fill = self.filling(album, found, chance)
        found["story"] = [{"kind": kind, "text": text} for kind, text in hero["story"]] if hero else self.story(album, fill, chance)
        if found["about"].count(". ") == 0:
            found["about"] += " " + dice("opening", album["title"]).choice(WORDS["opening"]).format(**fill)
        found.update(self.standing(album, chance))
        return found

    @staticmethod
    def filling(album, found, chance):
        """What the blanks of the ready sentences are filled with."""
        return {"artist": album["by"], "title": album["title"], "place": album["artist"]["from"], "studio": found["studios"][0].split(" (")[0], "producer": found["producers"][0],
                "weeks": chance.choice(["three", "five", "six", "nine"]), "genre": album["genres"][0].lower().replace("r&b", "R&B"), "song": chance.choice(album["tracks"])["title"],
                "critic": chance.choice(WORDS["critics"])}

    def story(self, album, fill, chance):
        kinds = ["background", "recording", "music", "artwork", "reception"] + (["legacy"] if self.today.year - album["date"].year > 15 else [])
        kinds = [kind for kind in kinds if kind not in ("artwork",) or chance.random() < 0.5]
        return [{"kind": kind, "text": chance.choice(WORDS["story"][kind]).format(**fill)} for kind in kinds]

    def standing(self, album, chance):
        """What the critics, the charts and the juries made of it."""
        found = {}
        if album.get("score"):
            reviews = []
            for by in chance.sample(WORDS["critics"], chance.randint(6, 9)):
                given = max(40, min(100, album["score"] + chance.randint(-9, 8)))
                stars = round(given / 10) / 2
                verdict, score = chance.choice([(f"{given / 10:.1f}/10", given), (f"{stars:g}/5", int(stars * 20)), (f"{given}/100", given)])
                reviews.append({"by": by, "score": score, "verdict": verdict, "url": "https://example.com/review"})
            found["critics"] = {"score": album["score"], "count": self.reviews(album), "reviews": reviews}
        if album["known"] >= 60 and album.get("kind", "a") != "s":
            best = max(1, round((101 - album["known"]) * 0.9))
            found["charts"] = [{"country": country.upper(), "place": min(100, best + chance.randint(0, 6 + place * 2))} for place, country in enumerate(chance.sample(["gb", "us", "de", "fr", "se", "au", "jp", "nl", "ca", "no", "it", "es"], 9))]
            found["charts"].sort(key=lambda peak: peak["place"])
        if album["known"] >= 80 and album["date"].year < self.today.year - 1:
            found["certifications"] = [{"country": country, "award": award, "times": times} for country, award, times in chance.sample([("GB", "platinum", 2), ("US", "gold", 1), ("CA", "platinum", 1), ("SE", "gold", 1), ("AU", "gold", 1)], 3)]
        honours = []
        for key, _, by, what, albums in self.prizes:
            if album not in albums:
                continue
            if key == "wavelength":
                honours.append({"by": "The Wavelength", "what": what, "year": "2025", "place": albums.index(album) + 1})
            elif key == "needle":
                honours.append({"by": "Needle & Groove", "what": what, "year": str(album["date"].year), "place": chance.randint(1, 5)})
            else:
                honours.append({"by": by, "what": what, "year": str(album["date"].year)})
        if honours:
            found["honours"] = honours
        return found

    @staticmethod
    def reviews(album):
        return 5 + album["known"] // 7

    def ranked(self, name, most, worth):
        """A list with the place each album had the time before; one in eight is new to it."""
        chance = dice(name, self.today)
        found = sorted(filter(self.is_out, self.albums), key=worth, reverse=True)[:most]
        return [(album, 0 if chance.random() < 0.12 else max(1, place + 1 + chance.choice([-9, -4, -2, -1, 0, 0, 1, 2, 3, 6]))) for place, album in enumerate(found)]

    def trending(self):
        fresh = lambda album: 45 if (self.today - album["date"]).days < 30 else 25 if (self.today - album["date"]).days < 90 else 0
        return self.ranked("trending", 60, lambda album: album["known"] + fresh(album) + (12 if "born" in album else 0) + dice("talk", album["title"]).random() * 20)

    def charts(self, country):
        sells = lambda name, old: self.ranked(f"{name} {country}", 50, lambda album: album["known"] * (1 if album["date"].year >= 2018 else old) + dice(name, country, album["title"]).random() * 24)
        return {"bestsellers": sells("bestsellers", 0.86), "mostplayed": sells("mostplayed", 0.8)}

    def text(self, albums, lists=None, prizes=False):
        """The catalogue's own text for `albums`, as `Catalog::encoded` writes it."""
        used = [place for place, artist in enumerate(self.artists) if any(album["artist"] is artist for album in albums)]
        artist_place = {self.artists[place]["name"]: at for at, place in enumerate(used)}
        genre_place = {name: at for at, name in enumerate(self.names)}
        album_place = {album["id"]: at for at, album in enumerate(albums)}
        near = {name: {} for name in artist_place}
        for place in used:
            artist = self.artists[place]
            for other, how in zip(artist["near"], CLOSEST):
                for one, two in ((artist["name"], other), (other, artist["name"])):
                    if one in near and two in artist_place:
                        near[one][two] = max(how, near[one].get(two, 0))
        out = [f"flaccy-discover\t1\t{self.today}"]
        out += [f"g\t{FAMILY[name]}\t{name}" for name in self.names]
        for name in artist_place:
            close = sorted(near[name].items(), key=lambda pair: (-pair[1], pair[0]))
            out.append("\t".join(["a", str(uuid.uuid5(uuid.NAMESPACE_DNS, name)), name, " ".join(f"{artist_place[other]}:{how}" for other, how in close)]))
        for album in albums:
            genres = " ".join(str(genre_place[genre]) for genre in album["genres"])
            score, count = album.get("score", 0), self.reviews(album) if album.get("score") else 0
            out.append("\t".join(map(str, ["r", album["id"], album["title"], "", artist_place[album["by"]], album["date"], album.get("kind", "a"), genres, score, count, album["known"],
                                           len(album["tracks"]), album["apple"], f"Music1/{album['id'][1:]}/{named(album)}.jpg", album["colour"]])))
        if prizes:
            out += ["\t".join(["p", key, family, title, " ".join(str(album_place[album["id"]]) for album in won)]) for key, family, title, _, won in self.prizes]
        for key, places in sorted((lists or {}).items()):
            ranked = [f"{album_place[album['id']]}:{was}" for album, was in places]
            out.append(f"l\t{key}\t{' '.join(ranked)}")
        return "\n".join(out) + "\n"

    def answer(self, album):
        """What Apple's lookup says of an album's songs; serve.py puts its own address before the samples."""
        songs = [{"wrapperType": "track", "kind": "song", "discNumber": 1, "trackNumber": track["number"], "trackName": track["title"], "artistName": album["by"],
                  "trackTimeMillis": track["seconds"] * 1000, "previewUrl": "{here}/apple/preview.wav"} for track in album["tracks"]]
        return {"resultCount": len(songs) + 1, "results": [{"wrapperType": "collection", "collectionId": album["apple"], "collectionName": album["title"], "artistName": album["by"]}] + songs}


def shard(identifier):
    value = 0x811C9DC5
    for byte in identifier.encode():
        value = (value ^ byte) * 0x01000193 & 0xFFFFFFFF
    return f"{value % 1024:03x}"


def write(folder, today):
    world = World(today)

    def put(path, text):
        file = folder / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(gzip.compress(text.encode(), 6, mtime=0) if file.suffix == ".bin" else text.encode())

    put("catalog.bin", world.text(world.albums, prizes=True))
    trending = world.trending()
    talked = {album["id"] for album, _ in trending}
    put("feed.bin", world.text([album for album in world.albums if album["id"] in talked or "days" in album], {"trending": trending}))
    for country in COUNTRIES:
        lists = world.charts(country)
        there = {album["id"] for places in lists.values() for album, _ in places}
        put(f"charts/{country}.bin", world.text([album for album in world.albums if album["id"] in there], lists))
    shards = {}
    for album in world.albums:
        shards.setdefault(shard(album["id"]), {})[album["id"]] = world.details(album)
        put(f"apple/{album['apple']}.json", json.dumps(world.answer(album), ensure_ascii=False))
    for name, albums in shards.items():
        put(f"albums/{name}.bin", json.dumps({"albums": albums}, ensure_ascii=False))
    for album in world.albums:
        for language, about in STORIES.get(album["title"], {}).items():
            albums = shards[shard(album["id"])]
            told = {**albums, album["id"]: {**albums[album["id"]], "about": about}}
            put(f"{language}/albums/{shard(album['id'])}.bin", json.dumps({"albums": told}, ensure_ascii=False))
    return len(world.albums)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("folder", type=pathlib.Path)
    parser.add_argument("--today", type=datetime.date.fromisoformat, default=datetime.date.today())
    options = parser.parse_args()
    print(write(options.folder, options.today), "albums in", options.folder)


if __name__ == "__main__":
    main()
