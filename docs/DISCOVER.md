# Discover

Discover answers one question: what should I own next, and is it any good? The library is the music a person has. Discover is the music they do not have yet: what came out, what is coming, what the critics said, what people are reading about, and what fits the music they already play. Every album ends at a way to own it.

It is Flaccy's counterpart of Crucible's Discover (`docs/DISCOVERY.md` in that repo), and it has to be better at one thing Crucible cannot do: Crucible needs a Trakt account to know the viewer. Flaccy's catalogue comes to the app whole and the taste is worked out on the device, so Discover is personal without an account, private without a promise, and still there without a network.

## 1. Where the music comes from

Checked against the live services and their terms on 2026-12-23.

| Source | Licence | What Discover takes from it |
| --- | --- | --- |
| MusicBrainz core data dump | CC0 | Albums, artists, dates, editions, track lists with lengths, barcodes, labels, and the exact Bandcamp, Qobuz, Apple and other store pages of a release |
| Wikipedia (English) | CC BY-SA 4.0 | Critics' scores publication by publication with a link to each review, credits, personnel, chart peaks, certifications, accolades, the album's story, the year's release lists, prize winners |
| Wikimedia's daily readership files | CC0 | What people are reading about this week, against how many usually do: Trending |
| Wikidata | CC0 | The bridge between the two, and the story in the person's own language |
| ListenBrainz | CC0 | Which artists are heard together |
| Apple's charts and store lookups | Apple's RSS and Search API terms | Best sellers and most played by country, covers, 30-second previews, the iTunes Store page |

What Discover does not use, and why:

- **Last.fm.** Its API terms allow personal, non-commercial projects only, and commercial use needs Last.fm's written consent first. Flaccy is sold, so nothing new is built on it. A person's own scrobbles still count as listening where Flaccy already has them.
- **Deezer.** Its API is for private, non-commercial use.
- **MusicBrainz genres, tags and ratings.** They are CC BY-NC-SA, unlike the core data. Genres come from Wikipedia.
- **Spotify.** No free access that fits, and no charts.

Wikipedia's text is adapted, so the catalogue and the album details are published under CC BY-SA 4.0 and every page that shows them says so and links to the article.

## 2. How it reaches the app

A builder (`linux/discover`, Rust; its `README.md` is the guide) runs on a schedule on Midgar's own machine, never in the Worker. It writes four files to R2, and `flaccy-api` serves them:

| Route (`https://api.midgarcorp.cc/v1/flaccy/discover/…`) | What | Changes |
| --- | --- | --- |
| `catalog` | The catalogue: about 30,000 albums and 10,000 artists with who they are heard with, and the prizes. The same file for everyone | Weekly |
| `feed` | What is trending, ranked, and the albums that are out lately or announced, with their newest facts | Daily |
| `charts/<country>` | Best sellers and most played in one of 45 countries, ranked | Daily |
| `albums/<shard>` | Everything about the albums of one of 1,024 shards, so opening a page tells the server only that it was one of some thirty albums | Daily |

The first three are one text format (`linux/shared/src/discover/catalog.rs` describes it), and the device lays the day's feed and its country's charts over the catalogue. All answers carry an `ETag`, so asking again costs a few bytes. No route takes anything about the person: no artist, no library, no listening.

**Everything else is worked out on the device** (`FlaccyCore/Discover`, mirrored in `linux/shared/src/discover`, both replaying `Fixtures/discover-golden.json`): the library and its plays are held against the catalogue there, and the result never leaves it. The shelves that say nothing about the person (Critics' Choice, New and Notable, Coming Soon, the prizes, On This Day, Hidden Gems, the decades) are drawn from the same catalogue in the same place, so a chip narrows them at once and without a network.

An album's id is `Q…` for one with a Wikidata item, `x…` for one a release list names before it has an article, and `a…` for one only Apple's stores name.

## 3. The page

One screen. From the top:

- **Today's Album.** One album a day, picked for this person: the best match between what they play and what the critics thought, fixed for a listening day (`DayStableOrder`) and never repeated within ninety days. Before there is any music to go by, the top of Trending. It has the cover, who and when, the critics' score, why it was picked, two lines of its story, **Want It**, **Get It** and a preview.
- **Genre chips.** All, then the person's own most-played genre families first. A chip narrows every shelf in place.
- **The shelves**, each hidden when fewer than four albums are left in it:

| Shelf | Personal | What is in it |
| --- | --- | --- |
| For You | yes | Albums by artists heard with the ones this person plays, best first, one per artist, a fresh hand every day |
| New from Your Artists | yes | Out in the last 120 days, or announced, by artists in the library |
| Trending This Week | | Albums ranked by how many people read about them, with places won and lost |
| New and Notable | | The last sixty days, by critics and readers |
| Because You Play … | yes | Up to two, each from one artist played lately |
| Critics' Choice | | The year's best-reviewed albums, ranked |
| Coming Soon | | Announced albums by date |
| Missing from Your Shelves | yes | The best-reviewed albums by artists the person already owns, with "You own 4 of 9" |
| Best Sellers in … | | The iTunes Store's album chart in the person's country: what people buy |
| Most Played in … | | Apple Music's chart in the person's country |
| Prize Winners | | Twenty-two prizes, from the Mercury, the Polaris and the Grammys by genre to the National Recording Registry, each with how many of its winners the person owns |
| Released on This Day | | Albums with a round birthday this week; one the person owns plays from the card |
| Hidden Gems | | High scores few people have read about, in the person's genres first |
| Through the Decades | | The best-reviewed albums of each decade |

An album the library has is never offered in a personal shelf. In the world's charts it stays in its place and says **In Your Library**, because a chart with holes is not a chart.

### Cards

A square cover with, where they apply: the rank as a large numeral with places won or lost; the critics' score; where it stands (**In Your Library**, **On Your Wantlist**, or "4 of 12" when only some of it is there); and a **+** that puts it on the Wantlist without leaving the page. Below: title, artist, and year with genre, or the date for one that is not out yet. A long press or a right click offers Open, Want It, Get It, Play Preview, Play (when owned), Go to Artist, Share and Not Interested. VoiceOver reads one sentence: "Lost Weekend by Phoebe Bridgers, 2026, critics 91 out of 100, on your wantlist".

## 4. The album page

The page of an album whether or not the library has it. An owned one offers Play and its own page.

1. **Header**: cover, title, artist, date, kind and length, genres, label, the critics' score, and where it stands. Actions: **Get It** (or **Play**), **Want It**, **Play Previews**, More (Share, Not Interested, Open on Wikipedia).
2. **You and this artist**: "You have played Radiohead 214 times and own 6 of their albums", when it is true.
3. **Critics**: the score, how many reviews it stands on, and every publication with its own score. A review with an address opens it.
4. **Tracks**: every song with its length, who wrote it, and a 30-second preview; songs the library already has are ticked.
5. **The story**: what the album is, then Background, Recording, Music, Reception and Legacy where the article has them. In the person's own language when that Wikipedia has the album.
6. **Who made it**: the players and the people behind the desk, with what each did. A name opens that artist's page.
7. **Around the world**: chart peaks and certifications by country.
8. **Honours**: the lists and prizes it is on.
9. **Details**: released, recorded, studio, label, producer, editions.
10. **More by the artist** and **Heard with it**: albums from the catalogue, owned ones marked.

A part with nothing in it is absent, never an empty box.

### Get It

A sheet with the places that sell or give the album, as files first: Bandcamp, Qobuz, the iTunes Store, then others MusicBrainz knows (Bleep, 7digital, HDtracks, Presto Music and the artist's own shop), then records and CDs through Discogs. A page MusicBrainz names opens the album itself; the others open a search for it. Each says what it gives ("Lossless files", "AAC files", "CD and vinyl"). On Linux the Downloads page is one of the places. Flaccy shows no prices and takes no part in the sale.

When the files arrive in the library, the Wantlist crosses the album off and says so, as it already does.

## 5. Search and filters

Search reads the catalogue on the device, so results stand on the page with the first letter: albums and artists, accents and punctuation ignored, the best-known first. Below them, after a pause of 300 ms, albums the catalogue does not hold come from the iTunes Store. An older answer never replaces a newer question. Recent searches stay on the device.

See All opens a shelf as a grid. The grid, the prizes, the decades and **Browse All**, which is the whole catalogue, share one set of filters: genre, decade, minimum score, kind (albums, EPs, live, soundtracks) and **Hide What I Own**, each choice with how many albums it would leave, and sorts by the shelf's own order, score, how well known, and date.

## 6. Every size of screen

The rule: a bigger window shows more, not the same thing larger. `DiscoverBoard` in the shared core (`linux/shared/src/discover/board.rs`) decides, so every client gives the same answer for the same room.

**The page**

| Content width | What it does |
| --- | --- |
| Under 700 | One column. Today's Album is a card; shelves scroll sideways |
| 700 and up | Today's Album lies on its side: cover, words, critics |
| From 1,100 × 620 | A **stage**: Today's Album beside a ranked Trending list that needs no scrolling, and shelves that share a line when they fit |
| From 1,600 | A third column beside the stage with Coming Soon as a calendar, and two shelves to a line throughout |

**The album page** stands on a board from 1,100 × 620: the header and its actions stay, and the body splits into columns that scroll on their own.

| Content width | Columns |
| --- | --- |
| Under 1,100 | One page, top to bottom |
| 1,100 | Tracks and story, beside critics, charts and details |
| 1,500 | Tracks, then the story, beside critics, charts and details |
| 1,800 | Tracks, the story, who made it, beside critics, charts and details |

**Browse** fills the width with cards and keeps the filters in a column of their own from 1,100.

Pointer and keyboard: hovering a card shows its actions, arrows move between cards and columns, Return opens, Escape goes back, a right click opens the menu.

## 7. States

- **First open, no cache**: the shape of the page, filled in as it lands. The catalogue follows the feed, so the world's shelves are up before the personal ones.
- **No network**: the last page, with a line saying how old it is. With nothing cached, the reason and Try Again.
- **No music yet**: the world's shelves, Today's Album from Trending, and one card where For You goes: add music and this fills with albums picked on this device.
- **Too little to go on** (fewer than three artists the catalogue knows): the personal shelves wait and say how many more.
- **A part of a page that fails** hides; the page still opens.

## 8. The business

Discover is where a person meets Flaccy before they have a file to play, and where one who has files finds the next. Two facts shaped it: two in five new installs never add music, and the free days begin with the first song of the person's own. Discover gives an empty Flaccy something to do and ends each visit with a way to get music in.

| | Free, always | Trial and Pro |
| --- | --- | --- |
| Today's Album | yes | yes |
| The world's shelves, charts, prizes, search, album pages, previews, Get It, Wantlist | yes | yes |
| For You, New from Your Artists, Because You Play, Missing from Your Shelves | | yes |

- One pick a day is free for good and is the best argument for the rest: it shows, every day, that Flaccy knows what this person likes.
- After the trial the four personal shelves become one card that says how many albums are waiting. It opens the paywall when it is tapped and never by itself.
- Linux has no purchase, so all of it is free there.
- Get It carries no commission today. The stores and their links are one list in the shared core (`stores.rs`, `DiscoverStores.swift`), which is where a partner tag would go; that needs accounts only the founder can open.
- What is counted, as anonymous signals under the existing Usage Counts switch: Discover opened, an album opened, wanted, Get It opened and which store, the locked card tapped. Never which album.

## 9. The words for it

- Discover, in the tab bar, the sidebars and the listings. The line under it: **Find what to own next.**
- The claim, everywhere: **Picked on your device, from the music you play. No account. Nothing leaves it.**
- Store pictures come from the demo's invented catalogue (section 10), never from real covers.

The store texts, screenshots, landing page and announcement are in `docs/marketing-discover.md`.

## 10. The demo

`--seed-screenshots` on Apple and `FLACCY_DEMO=1` on Linux serve Discover from an invented catalogue bundled with the debug builds: albums, artists, reviews, charts, stories and prizes that do not exist, with drawn covers, so any picture of it can go in a store. It covers every shelf, every state of a card and an album page with every section.

## 11. The watch

The watch shows Today's Album and Trending with the cover, the score and Want It, which reaches the phone's Wantlist. Nothing else fits a wrist.
