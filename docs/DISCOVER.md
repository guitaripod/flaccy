# Discover

Discover answers one question: what should I own next, and is it any good? The library is the music a person has. Discover is the music they do not have yet: what came out, what is coming, what the critics said, what people are reading about, and what fits the music they already play. Every album ends at a way to own it.

It is Flaccy's counterpart of Crucible's Discover (`docs/DISCOVERY.md` in that repo), and it is better at one thing Crucible cannot do: Crucible needs a Trakt account to know the viewer. Flaccy's catalog comes to the app whole and the taste is worked out on the device, so Discover is personal without an account, private without a promise, and still there without a network.

This is the design as built, on the iPhone, the iPad, the Mac, Linux and the watch.

## 1. Where the music comes from

Checked against the live services and their terms on 2026-12-23.

| Source | License | What Discover takes from it |
| --- | --- | --- |
| MusicBrainz core data dump | CC0 | Albums, artists, dates, editions, track lists with lengths, songwriters, barcodes, labels, and the exact Bandcamp, Qobuz, Apple and other store pages of a release |
| Wikipedia (English) | CC BY-SA 4.0 | Critics' scores publication by publication with a link to each review, credits, personnel, chart peaks, certifications, accolades, the album's story, the year's release lists, prize winners |
| Wikimedia's daily readership files | CC0 | What people are reading about this week, against how many usually do: Trending |
| Wikidata | CC0 | The bridge between the two, and the story in the person's own language |
| ListenBrainz | CC0 | Which artists are heard together |
| Apple's charts and store lookups | Apple's RSS and Search API terms | Best sellers and most played by country, covers, half a minute of each song, the iTunes Store page |

What Discover does not use, and why:

- **Last.fm.** Its API terms allow personal, non-commercial projects only, and commercial use needs Last.fm's written consent first. Flaccy is sold, so nothing new is built on it. A person's own scrobbles still count as listening where Flaccy already has them.
- **Deezer.** Its API is for private, non-commercial use.
- **MusicBrainz genres, tags and ratings.** They are CC BY-NC-SA, unlike the core data. Genres come from Wikipedia.
- **Spotify.** No free access that fits, and no charts.

Wikipedia's text is shortened, so the catalog and the album details are published under CC BY-SA 4.0. Discover's page ends with "The albums and what is said of them come from MusicBrainz, Wikidata, ListenBrainz, Apple and Wikipedia, whose words are shortened here and shared under CC BY-SA 4.0", an album's page with "From MusicBrainz, Wikidata and Wikipedia, whose words are shortened here and shared under CC BY-SA 4.0. Previews provided courtesy of iTunes", and every name in them leads to its page, Wikipedia's to the album's own article.

## 2. How it reaches the app

A builder (`linux/discover`, Rust; its `README.md` is the guide) runs every morning at 06:45 on Midgar's own machine (`ops/flaccy/discover.sh`, `ops/systemd/midgar-flaccy-discover.timer`): the news, the readers, the charts and new covers every day, the whole catalog every week, a new MusicBrainz dump every thirty days. It checks what it made against what is out, and puts out only what changed.

The apps read the files straight from storage, `https://flaccy-discover.midgarcorp.cc` (R2 behind Cloudflare's cache), and no Worker stands in between: the account's plan allows every app together 100,000 Worker requests a day at 10 ms each, and one busy morning of Discover would have taken them from everything else. `flaccy-api` only takes the files in, by `PUT /v1/discover/<file>` with a key the job alone holds.

| File | What | Changes |
| --- | --- | --- |
| `catalog.bin` | 34,000 albums by 7,000 artists with who they are heard with, their genres, scores and prizes. The same file for everyone, 3.2 MB | Weekly |
| `feed.bin` | What is trending, ranked, and the albums that are out lately or announced, with their newest facts | Daily |
| `charts/<country>.bin` | Best sellers and most played in one of 45 countries, ranked | Daily |
| `albums/<shard>.bin` | Everything about the albums of one of 1,024 shards, so opening a page tells the server only that it was one of some thirty albums | When something in it did |

The first three are one text format (`linux/shared/src/discover/catalog.rs` describes it), and the device lays the day's feed and its country's charts over the catalog. Every file is gzipped and carries an `ETag`, so asking again costs a few bytes. Nothing about the person is ever asked with: no artist, no library, no listening.

**Everything else is worked out on the device** (`FlaccyCore/Discover`, mirrored in `linux/shared/src/discover`, both replaying `Fixtures/discover-golden.json`): the library and its plays are held against the catalog there, and the result never leaves it. The shelves that say nothing about the person (Critics' Choice, New and Notable, Coming Soon, the prizes, On This Day, Hidden Gems, the decades) are drawn from the same catalog in the same place, so a chip narrows them at once and without a network. What does go out: covers and half minutes are asked of Apple, the story in the person's language of Wikipedia.

**The library is recognized by names**, since few files carry an id. An artist is known by every name they sign albums with (Kanye West and Ye), an album by its other names too ("The White Album", its title in its own letters) and a double album by either half. Articles, "&" and "and", apostrophes, signs that stand for letters (Ke$ha), editions, "Vol. One" and "Volume 1", and a film's "Original Motion Picture Soundtrack" make no difference. Where two records of one artist then read alike, the one spelled like the files is meant, then the one of the same year. These rules (`DiscoverNames.swift`, `linux/library/src/discover/names.rs`) are looser than the library's own, which decide what is grouped on a page and stay as they are. What they miss is mostly what the catalog does not hold: box sets, best-ofs, remixes, game scores.

An album's id is `Q…` for one with a Wikidata item, `x…` for one a release list names before it has an article, and `a…` for one only Apple's stores name.

## 3. The page

One screen, and Discover is a tab of its own on the iPhone (Home, Library, Discover, Recap, Search) and a place in every sidebar (⌘8). Its bar holds Browse All, the Wantlist and Search. From the top:

- **Today's Album.** One album a day, picked for this person: the best match between what they play and what the critics thought (75 or better), fixed for a listening day, which turns at five in the morning, and never repeated within ninety days. Before there is any music to go by, the first that fits of the trending. It has the cover, who and when, the critics' score, why it was picked ("Because you play Meridian Wolde"), how its story begins, and three buttons: **Wantlist** (a plus, a checkmark once it is on it), **Get It** and half a minute of its songs. On a short iPhone the story gives way so that the buttons stay in sight.
- **Genre chips.** All, then the person's own most-played genre families first. A chip narrows every shelf in place.
- **The shelves**, each hidden when fewer than four albums are left in it:

| Shelf | Personal | What is in it |
| --- | --- | --- |
| For You | yes | Albums by artists heard with the ones this person plays, best first, one per artist, at most three for the same reason, a fresh hand every day |
| New from Your Artists | yes | Out in the last 120 days, or announced, by artists in the library |
| Trending This Week | | Albums ranked by how many people read about them, one place per artist, with places won and lost |
| New and Notable | | The last sixty days, by critics and readers |
| Because You Play … | yes | Up to two, each from one artist played lately |
| Critics' Choice | | The year's best-reviewed albums, ranked; last year's until twenty of this year's have been judged |
| Coming Soon | | Announced albums by date |
| Missing from Your Shelves | yes | The best-reviewed albums by artists the person already owns, with "You own 4 of 9" |
| Best Sellers | | The iTunes Store's album chart in the person's country: what people buy |
| Most Played | | Apple Music's chart in the person's country |
| Prize Winners | | Twenty-two prizes, from the Mercury, the Polaris and the Grammys by genre to the National Recording Registry, each with how many of its winners the person owns |
| Released on This Day | | Albums with a round birthday this week; one the person owns plays from the card |
| Hidden Gems | | High scores few people have read about, in the person's genres first |
| Through the Decades | | The best-reviewed albums of each decade |

- **Browse All** near the foot, and the sources.

An album the library has is never offered in a personal shelf. In the world's charts it stays in its place and says **In Your Library**, because a chart with holes is not a chart. An album the library has in part, or only in a lossy copy, keeps Get It beside Play.

### Cards

A square cover with, where they apply: the rank as a large numeral with places won or lost; the critics' score; where it stands (**In Your Library**, **You Own This**, **On Your Wantlist**, or "4 of 12" when only some of it is there); and a **+** that puts it on the Wantlist without leaving the page. Below: title, artist, and year with genre, or the date for one that is not out yet. An album without a cover is drawn in its own colors with its name on it. A long press or a right click offers Add to Wantlist, I Own This, Get It, Play Preview, Play and Go to Album (when owned), Go to Artist, Share and Not Interested, which can be taken back. VoiceOver reads one sentence: "Halo Halo by LUMEN5, 2026, critics 79 out of 100, on your wantlist".

**I Own This** is for an album a person has on a disc or anywhere else the library does not see. It is in the menu of every album, in the menu of its page and at the top of Get It, and can be undone in the note that follows. From then on the album is theirs: it says You Own This, its main button says Owned with a disc and takes the mark off again, it leaves the Wantlist and every shelf that offers something, Today's Album goes on to another when it was the one, and it counts in "You own 4 of 9", in the prizes and for Hide What I Own. What says "in your library" still means the library alone. Get It stays, since a record on the shelf is no file. Got It on the Wantlist marks an album the same way.

What is shared is Flaccy's own page of the album (`flaccy.midgarcorp.cc/a/…`), which opens it in whatever player the other person has.

## 4. The album page

The page of an album whether or not the library has it. An owned one offers Play and its own page.

1. **Header**: cover, title, artist, date, kind and length, genres, the critics' score, and where it stands, with the same three buttons as Today's Album.
2. **You and this artist**: "214 plays · 6 of 9 albums in your library", when it is true.
3. **Critics**: the score, how many reviews it stands on, and every publication with its own score. A review with an address opens it.
4. **Songs**: every one with its length, who wrote it, and half a minute of it; songs the library already has play whole. What plays goes on while the person walks through the app, and is paused, passed over and stopped from any page, the lock screen and the media keys. One songwriter for the whole album is said once, under Details.
5. **The story**: what the album is, then Background, Recording, Music, Artwork, Reception and Legacy where the article has them. In the person's own language when that Wikipedia has the album. The link under it reads on at Grokipedia, asked for the English article's title with a HEAD request, and at the Wikipedia article only where Grokipedia has no page; the words at the foot of the page always lead to that article, as its licence asks.
6. **Who made it**: the players and the people behind the desk, with what each did.
7. **Around the world**: chart peaks and certifications by country.
8. **Honors**: the lists and prizes it is on.
9. **Details**: released, recorded, studio, label, producer, songwriter, editions.
10. **More by the artist** and **Heard with it**: albums from the catalog, owned ones marked.

A part with nothing in it is absent, never an empty box.

### Get It

A sheet with the places that sell or give the album, files first: Bandcamp, Qobuz, the iTunes Store, then others MusicBrainz knows (Bleep, 7digital, HDtracks, Presto Music and more), then records and CDs through Discogs. A page MusicBrainz names opens the album itself; the others open a search for it. Each says what it gives ("Lossless files", "AAC files", "CDs and vinyl") and opens in the browser. Flaccy shows no prices and takes no part in the sale, and the sheet says so.

When the files arrive in the library, the album leaves the Wantlist by itself.

## 5. Search and filters

Search reads the catalog on the device, so results stand on the page with the first letter: albums and artists, accents and punctuation ignored, the best-known first. After a pause of 300 ms, albums the catalog does not hold come from the iTunes Store. An older answer never replaces a newer question. On the iPhone the recent searches stay on the device.

The library's own search and Discover's are one: while words stand in the field, a switch **Library | Discover** beside it carries them from one to the other on every client, and a library without a match offers Search Discover.

See All opens a shelf as a grid. The grid, the prizes, the decades and **Browse All**, which is the whole catalog, share one set of filters: genre, decade, the critics' score, kind (albums, EPs, live, soundtracks) and **Hide What I Own**, each choice with how many albums it would leave, and sorts by the shelf's own order, best reviewed, best known, newest and oldest. An artist's wall is never narrowed by the chip of the page it was opened from.

### The ways in

- **Home** shows Today's Album in a section of its own, on every client. It was picked days ahead, so Home shows it at once, without the catalog and without a network; it looks for newer picks by itself at most once an hour, and over a metered connection it picks from what is there. "Not Interested" and its Undo work from there too.
- **An artist's page** has a shelf **Not in Your Library** with the artist's albums the person lacks, which opens the artist's wall.
- **The Wantlist** opens Discover's page of an album or an artist the catalog knows.
- **The library's search**, by the switch above.

## 6. Every size of screen

The rule: a bigger window shows more, not the same thing larger. `DiscoverBoard` in the shared core (`linux/shared/src/discover/board.rs`) decides, so every client gives the same answer for the same room, and `FrontPage` (`front_page.rs`) says what stands where.

**The page**

| Content width | What it does |
| --- | --- |
| Under 700 | One column. Today's Album is a card; shelves scroll sideways |
| 700 and up | Today's Album lies on its side: its cover, and beside it the words and how its story begins, four lines of it on a page of 700 points in height, else two |
| From about 940 | The story and the critics leave the words for a column of their own (`Lying`) |
| From 1,100 × 540 | A **stage**: Today's Album beside a ranked list that needs no scrolling |
| From 1,600 | Two lists beside it, the second what is coming, by its dates; two shelves to a line |
| From 2,500 | Three lists: what the critics chose joins |
| From 3,200 | Four lists, with what sells, and three shelves to a line |

Each place of the stage takes the next best shelf when a chip leaves too little of its own, and what the stage shows is not shown again below. Today's card never grows past 1,480.

**The album page** stands on a board from 1,100 × 540: the header and its actions stay, and the body splits into columns that scroll on their own.

| Content width | Columns |
| --- | --- |
| Under 1,100 | One page, top to bottom |
| 1,100 | Songs and story, beside critics, charts and details |
| 1,500 | Songs, then the story, beside critics, charts and details |
| 1,800 | Songs, the story, who made it, beside critics, charts and details |
| 2,700 | The same with a wall of covers in a fifth column: more by the artist and what is heard with it |

**Browse** fills the width with covers and keeps the filters in a column of their own from 1,100. **Search** is a plain grid of covers, on a narrow iPhone rows with title, artist and facts on three lines. **Home's card** is a banner whose words, story and score come in as it gets wider (`Banner`).

**A phone on its side** has little height. Today's card lies there without its story and is no taller than its words, so its buttons stand clear of the tab bar on every iPhone; from 620 the number of reviews stands beside the score instead of under it.

**An open iPhone Duo on its side** is two pages with nothing playing, and Discover keeps clear of the fold between them: today's card has its cover, its score and its facts on one page and its words and buttons on the other; an album's page becomes two that scroll on their own, the album and what was said of it, then its songs, its story and its people; walls and search put as many covers on one side as on the other. Where the bars run down a side edge, the Wantlist stands at their foot under the thumb, and on an album's page Get It and the Wantlist do.

**At the accessibility text sizes** on iPhone and iPad a name takes a second line under its cover and in search, a shelf's covers are up to 1.45 times as wide so the words under them keep their room, walls and search give each row the height of its longest name, and Get It and the filters open as a whole sheet. An open page follows when the size changes over it.

In a narrow Linux window (from 360) the facts wrap between facts and never inside one, and the way back leaves the corner while the page is read on.

Pointer and keyboard, on the Mac and on Linux: hovering a card shows its actions and a right click opens the menu. Tab stops once at each shelf, list, wall and row of buttons, at what had the keys last there; the arrows go to the nearest album or link on that side, from one shelf to the next and between the columns; Return opens, and Escape goes back to the album the keys were on. Down in the search field goes to what it found. Space plays and pauses, except on a button, which it presses.

While a Mac window is pulled larger the same albums only move and grow, and a sharper cover is asked for once it is needed; another shelf comes in where the room for it begins. The page an album was opened from takes the new size when it is back.

Behind the words stands the cover's own color, and how strong it may be is one rule (`Wash.strength`, `covers::strength`): the lighter the cover, the thinner its wash, so white words keep their contrast on a white cover.

## 7. States

- **First open, no cache**: the shape of the page, filled in as it lands. The day's feed comes first, so the world's shelves are up before the personal ones.
- **No network**: the last page, with a line saying how old it is. With nothing cached, the reason and Try Again.
- **No music yet**: the world's shelves, Today's Album from the trending, and one card where For You goes: "Discover starts with your music", with Add Music.
- **Too little to go on** (fewer than three artists the catalog knows): the same card says how many of them Flaccy recognizes so far.
- **A part of a page that fails** hides; the page still opens.
- **The day turns while the page is open**: at five the page picks anew.

## 8. The business

Discover is where a person meets Flaccy before they have a file to play, and where one who has files finds the next. Two facts shaped it: two in five new installs never add music, and the free days begin with the first song of the person's own. Discover gives an empty Flaccy something to do and ends each visit with a way to get music in.

| | Free, always | Trial and Pro |
| --- | --- | --- |
| Today's Album, on Home, in Discover and on the watch | yes | yes |
| The world's shelves, charts, prizes, search, album pages, previews, Get It, Wantlist, an artist's missing albums | yes | yes |
| For You, New from Your Artists, Because You Play, Missing from Your Shelves | | yes |

- One pick a day is free for good and is the best argument for the rest: it shows, every day, that Flaccy knows what this person likes.
- After the trial the four personal shelves become one card that says how many albums are waiting. It opens the paywall when it is tapped and never by itself. The paywall names Discover among what Pro gives: "Discover, picked for you".
- Linux has no purchase, so all of it is free there.
- Get It carries no commission today. The stores and their links are one list in the shared core (`stores.rs`, `DiscoverStores.swift`), which is where a partner tag would go; that needs accounts only the founder can open.
- What is counted, as anonymous signals under the existing Usage Counts switch (`FlaccyLifestream`): `discover`, `discover_album` and `discover_get_it` opened, and `discover_want`. Never which album, artist or store.

**App Review** (the guidelines read again on 2026-12-23). Guideline 3.1.1 is about unlocking features or content inside an app. Get It unlocks nothing: it opens the album's page at a store the person picks, in the browser, Flaccy gets nothing from the sale, shows no price and no call to buy elsewhere what the app sells itself. The files a person buys there are theirs in any player. The review notes say this in one sentence, because a reviewer who meets the word Bandcamp should not have to guess. Previews are Apple's own half minutes, credited to iTunes and with the iTunes Store among the places.

## 9. The words for it

- Discover, in the tab bar, the sidebars and the listings. The line under it: **Find what to own next.**
- The claim, everywhere: **Picked on your device, from the music you play. No account.** With room for a second sentence: **Nothing you play is sent anywhere for it.** Not "nothing leaves it": covers and previews are asked of Apple, a story of Wikipedia and its page of Grokipedia, and the words must hold for those too.
- The button is called **Wantlist**, like the place it leads to. Where that name is too long for half a phone, the button has a shorter word of its own (Spanish Deseos, French Mes envies).
- American English in the app and the listings: catalog, Honors, recognize.
- Store pictures come from the invented world (section 10), never from real covers.

The store texts, pictures, landing page and announcement are in `docs/marketing-discover.md`.

## 10. The demo

`scripts/discover/serve.py --demo` serves a world that does not exist: 79 artists, 160 albums, their critics, charts, stories, prizes and covers, in the same files as the real ones and dated from today (`--today` names another day), with a stand-in for Apple's store beside it. `FLACCY_DISCOVER_URL`, `FLACCY_DISCOVER_COVERS` and `FLACCY_DISCOVER_APPLE` point a Debug app, or Linux under `FLACCY_DEMO=1`, at it, and `FLACCY_DISCOVER_DAY=2026-12-24` gives a Debug app on Apple's systems the same day, so every picture shows one page. It belongs to the demo library that `--seed-screenshots` and `linux/demo-seed.sh` make (27 of the albums are that library's own), so Discover knows its listener, and any picture of it can go in a store. It covers every shelf, every state of a card and an album page with every part. Its words live in `scripts/discover/demo/*.json`, its covers are drawn by `pictures.py` and `covers.py` beside them, and its people are made up.

The stores in Get It are real names, so the sheet stays out of store pictures. The demo's words are English; today's album also has the beginning of its story in the other languages of the store pictures (`stories.json`), served under the language's own address (`http://…:8771/de`).

## 11. The watch

A row among the music on the watch, Today's Album, leads to Discover: the album with its cover, the critics' score, why it is there and **Wantlist**, then the ten trending, each on a page of its own. The phone sends what the watch shows (a week of picks and the list, about 5 KB) with everything else it tells it, so the row is there out of reach of the phone; covers come over the watch's own network and are kept only for the albums last sent. An album put on the Wantlist on the wrist shows it at once and reaches the phone when the two next meet, again and again until it has. There is no page of its own beside Now Playing, which would push the library away, and nothing of it shows on a watch without music.
