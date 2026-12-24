# flaccy-discover

Builds the files Flaccy's Discover reads. `docs/DISCOVER.md` is the design, `linux/shared/src/discover` the format the apps read them in, and `ops/flaccy/discover.sh` the job that runs all of this on arch every morning.

## What comes out
`catalogue <folder>` and `day <folder>` write, and `publish` puts out at `https://flaccy-discover.midgarcorp.cc`, each gzipped:

| File | What | Changes |
|---|---|---|
| `catalog.bin` | 34,000 albums with their artists, genres, scores, neighbours and prizes (about 3.2 MB) | weekly |
| `feed.bin` | new and coming albums, what is read about most (about 110 KB) | daily |
| `charts/<cc>.bin` | what 45 countries buy and play | daily |
| `albums/<000–3ff>.bin` | the details of every album in 1,024 parts, by the hash of its id | the parts that changed |

## Steps
Each reads what the ones before it left in `<folder>/state.sqlite`, so any of them can be run again alone. `--folder` defaults to `~/.local/share/flaccy-discover`; the job uses its `state` subfolder.

| Step | What it does | Took |
|---|---|---|
| `known` | asks Wikidata for every album with a MusicBrainz id and an English article | 2 min |
| `dump <tables>` | reads the unpacked tables of a MusicBrainz dump: artists, songs, labels, first dates, barcodes, store links | 24 s once they are unpacked |
| `articles [--changed]` | reads the articles' wikitext, 50 at a time; `--changed` asks which have a new revision first | |
| `prizes` | reads who won 22 prizes from Wikipedia's lists | 3 min |
| `near` | asks ListenBrainz who is heard with whom | 8 min |
| `names` | asks Wikidata for the English article of every artist who signs albums with more than one name | 10 s |
| `news` | reads Wikipedia's lists of this year's and next year's albums, their articles and artists | 12 min |
| `readers` | reads Wikimedia's counts of readers, one file a day: the last 14 days and one day of each of the six weeks before | 50 s a day |
| `covers [--news] [--searches N]` | finds the covers in Apple's stores by id and barcode, then by name, one search every 3 s | 98 min for 1,500 searches |
| `colours` | reads the colour of every cover that has none yet | 1 min for a few hundred |
| `charts` | reads Apple's feeds of what 45 countries buy and play | 2 min |
| `catalogue`, `day` | put the files together, from the state alone | seconds |
| `check <folder> [--before <folder>]` | fails when a file is broken or much smaller than what is out | 1 s |
| `publish <folder> <out> --key <file>` | sends what differs from `<out>` to flaccy-api, the feed last, and reads it back | |
| `tidy` | forgets what nothing has used for 400 days | seconds |

Nothing is asked of a source that was asked before unless it has changed or enough time has passed: an album not found in Apple's stores is searched for again after 90 days, one from the news after 4.

## Looking at it
- `inspect` says what the readers made of the stored articles: how many albums have a score, a story, writers, and which genres nobody has a place for.
- `try <folder> [library.sqlite] [--days 7] [--family jazz] [--country fi]` prints the page somebody would see, from a copy of Flaccy's own database, opened read-only.
- `scripts/discover/serve.py <folder>` serves a folder the way the storage does; `FLACCY_DISCOVER_URL` points a Debug app, or Linux under `FLACCY_DEMO=1`, at it.

## Rules
- **Sources.** MusicBrainz's core data and Wikidata are CC0. Wikipedia's words are CC BY-SA: every story carries its article's address and the apps name it. A critic's score is a number with the critic's name and a link, never their words. Covers are never stored or put out, only their address on Apple's servers and one colour.
- **Manners.** One request at a time to each source, a refusal is waited out as long as it asks, and `DISCOVER_USER_AGENT` names the client (nothing about the person who runs it).
- **A changed reader needs no fetching.** The state keeps the articles whole: run `catalogue`, `day` and `check` again.
- **The format is shared.** A field added in `linux/shared/src/discover` goes into `Core/FlaccyCore/Sources/FlaccyCore/Discover` with it, and the golden file is written again: `FLACCY_WRITE_DISCOVER_GOLDEN=1 cargo test -p flaccy-library discover`. An app that is out already must still read the file: a line of a sort it does not know is passed over, and a field may only be added at the end of a line.
- **One name for an artist.** An artist goes by the name of their English article where they sign albums with it (Kanye West, Jay-Z), else by MusicBrainz's (The Chicks, MARINA). Their other names, what an article's opening sets in bold ("The White Album") and MusicBrainz's title where it differs go into the file as other names, by which an album in somebody's library and a search find it. No client shows them.
- **An album in two articles.** A soundtrack that shares its film's article is read from its own section and counts one in a hundred of the readers.
- **A genre nobody named** is filled in from what the artist mostly makes.

Tests: `cargo test -p flaccy-discover --manifest-path linux/Cargo.toml`.
