# Flaccy 2.5: Discover on the store

Discover ships in 2.6.0: 2.5.0, which this page was written for, was still waiting for review on 25 December 2026 when 2.6.0 with the Apple TV app took its place, texts, notes, event and all. What it is and why it is built this way is in `docs/DISCOVER.md`; this page is about how it is sold, what has to be true before it goes to review, and how to tell afterwards whether it worked.

## The pitch

**Find what to own next.** One album a day, and shelves of records to own next, picked on your device from the music you play. No account.

- Streaming services recommend what they rent. Flaccy recommends what to own, tells you why, lets you hear half a minute of every song and shows who sells the files.
- It is the first thing in Flaccy that is worth opening with an empty library, and two in five new installs never add music.
- It is free apart from the four shelves picked for the person (For You, New from Your Artists, Because You Play, Missing from Your Shelves). Those belong to the trial and Flaccy Pro, and one pick a day stays free for good.

The words that must hold everywhere are in `docs/DISCOVER.md`, section 9. Never "nothing leaves your device" about Discover: covers and previews come from Apple and a story from Wikipedia.

## What 2.5 changes on the store

| Where | What | State |
|---|---|---|
| Descriptions, What's New, promotional text, 21 languages, iOS and Mac | 2.4.1's texts with a section "Find what to own next" after the library's; where a language had no room left, its least needed lines went (Hold to compare, where Flaccy Server runs). Discover leads What's New and the promotional text | `store/metadata/{ios,macos}/version/2.5.0/` |
| Review notes | Where Discover is, what is free, why Get It is within 3.1.1, whose facts and previews these are | `store/review-notes-2.5.0.txt`, `store/review-notes-2.5.0-macos.txt` |
| iPhone set, 15 languages | Discover is slide 3 ("Find what to own next.") in place of Share Lyrics | `store/shots/iphone/` |
| iPad set, 15 languages | Discover is slide 2 in place of Scrobbling | `store/shots/ipad/` |
| iPhone Duo set, 15 languages | Discover is slide 2 and its album page, cover beside the songs, slide 7 | `store/shots/duo/` |
| Mac set | Discover is slide 2 at full width in place of Scrobbling | `store/shots/mac/` |
| midgarcorp.cc/flaccy | A Discover scene under the hero and the question "Does Flaccy help me find new music?", both shown once the store serves 2.5 and never before | `web/midgarcorp/src/pages/flaccy/index.astro` |
| README | Discover among the features, with a picture | `README.md` |
| X | One post with two pictures, posted only on the founder's word | `marketing/announce-2.6.0/thread.md` |

Subtitle and keywords stay as they are: people search for a player and for formats, and Discover is why they stay.

Every picture shows the invented world (`docs/DISCOVER.md`, section 10). Get It names real stores, so it is in no picture.

## Before 2.5 goes to review

1. **Age rating, for the founder to decide.** Flaccy is rated 4+. Discover shows the covers of records sold with a warning and plays half a minute of them. Apple Music, Spotify and Last.fm are 12+, Bandcamp 17+; MusicHarbor, MusicBox, Plexamp and Doppler are 4+ (iTunes lookup, 24 December 2026). My advice is to answer the questions again with Infrequent for Profanity or Crude Humor and for Mature or Suggestive Themes, which [Apple's table](https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions/) puts at 9+. `asc age-rating view --app-info-id <id>` shows today's answers.
2. **Privacy policy.** Put this section into `web/midgarcorp/src/content/legal/flaccy/privacy.html` after "Other service lookups", with the new date, on the day the build goes to review. It must not stand there before, because the page says what the shipped app does.

   > **Discover**
   >
   > Versions of the app from 2.5 on have Discover. Its catalog, the day's news, the charts of your country and the details of an album are files that everyone gets alike, and the app reads them from Midgar's storage at flaccy-discover.midgarcorp.cc. Like any request they arrive with your IP address, and they carry no identifier of yours. The address of a chart names the region your device is set to, and the address of an album's details names one of 1,024 groups of albums, never the album. What Discover picks for you is worked out on your device from your library and your play history, and nothing of either is sent anywhere for it.
   >
   > Covers come from Apple's image servers. When you open an album or play a preview, the app asks Apple's iTunes lookup for that album's songs and their clips, and what you type into Discover's search also goes to Apple's iTunes Search, for albums the catalog does not have. When your language is not English, the app asks Wikidata and Wikipedia for the opening of the album's article in your language. Versions after 2.5 also ask Grokipedia whether it has a page about the album, so the link under its story leads there. Get It opens the store you pick in your browser. None of these requests carries an identifier of yours.

3. **The privacy label stays as it is.** Discover adds no data type: what it counts is Product Interaction, not linked, which the label already has.
4. `src/data/landing/flaccy.json` gets Discover among its features once 2.5 is live, because the pages for language models and the app list read it without the version gate.
5. The daily job has run for a week without a gap: `ops-health` lists it as `flaccy-discover`.
6. What's New ends with Play Here, which reached master after 2.4.1's builds 138 and 76. If a later build of 2.4.1 ships it, take that last paragraph out of all 42 files, and its sentence out of both review notes.
7. The build for review is made with `midgar ship flaccy --version 2.5.0`. The nightly TestFlight job counts one patch above the newest version in App Store Connect, so its builds of master carry Discover as 2.4.1 until a 2.5.0 can be edited there. A 2.4.1 for the store, should one be needed first, is cut from `6731c958b`, the last commit before Discover.
8. Linux goes out beside it as 2.5.0 (`linux/Cargo.toml`, `linux/packaging/PKGBUILD`, tag `linux-v2.5.0`), and `linux/RELEASE_NOTES.md`, which the About window shows, begins with:

   > **Discover.** The music you don't have yet: one album a day, what is new and what is coming, what the critics said, and what fits the music you already play. It is worked out on your computer from your own library and plays, with no account, and all of it is free on Linux.
   >
   > **A page for every album.** Its reviews, its songs with half a minute of each, who made it, its story and its charts. Get It shows who sells the files, and the Wantlist keeps what you want until it is in your library.

9. The server inside Flaccy for Mac is compiled again first. `midgar ship` takes `Core/FlaccyServerEmbed/Artifacts` from `~/Dev/midgar` as it finds it, and the copy there is from 20 December 2026 (server 1.6.0), while the source is at 1.8.0. Run `scripts/server-core/build-embed.sh` there and `swift test` in `Core/FlaccyServerEmbed`, then turn on Share this Mac's library once in the Mac build. Discover itself does not need it.

## Baseline

Read on 2026-12-24 from Libra (`libra app flaccy --markdown`), 28 report days through 2026-12-22. 2.4.0 had been live for two days on the Mac and was waiting for review on iPhone and iPad, so part of what follows 2.5 belongs to 2.4.

| Platform | First-time downloads | Change | Purchases | Active in the week of Dec 14 |
|---|---|---|---|---|
| All | 262 | +19% | 7 | 99 |
| iPhone | 169 | steady | 5 | 73 |
| iPad | 17 | +55% | 0 | 7 |
| Mac | 44 | +52% | 3 | 19 |
| Apple Watch | 32 | x2.9 | 0 | - |

- Sales: about €220 from 8 sales in the 28 days. 4.2★ from 15 ratings.
- New installs: 58 in the week of Dec 14.
- First run, about 520 new installs over twelve weeks: 81% opened Add Music, 73% had a library, 51% began the trial, 58% saw the plans.
- Back in the first week after the week of installing: 24, 20, 24, 19, 11, 11 and 18% (newest first). In the fourth: 2 to 6%.

## Targets for the 28 days after 2.5.0 goes live

Discover is meant to bring people back and to give an empty library something to do, so it is judged by that before downloads.

- **Back in the first week: 30%** or more for two weeks of installs in a row, from a mean of 18%.
- **Back in the fourth week: 10%**, from 2 to 6%.
- **Trials begun: 60%** of new installs, from 51%. A person who has found an album they want has a reason to bring in the ones they own.
- **Discover opened by half** of the installs active in a week, an album's page by a third, something put on the Wantlist by one in seven.
- **First-time downloads: 320**, from 262, with the iPad and the Mac ahead of the iPhone, because their second picture is Discover's.

Read again with `libra app flaccy --markdown` ("First-run funnel" and "Retention by install week"), and the features with `midgar metrics query feature_installs --app flaccy --by dim`, under the names `discover`, `discover_album`, `discover_want` and `discover_get_it`. If the first two targets are missed and Discover itself is opened, look at Today's Album first: it is the one part that promises something new tomorrow.

## Later, if it works

- A partner tag on the stores that pay one. The list is in one place (`DiscoverStores.swift`, `stores.rs`), and the accounts have to be opened by the founder.
- Another in-app event, for a week of prize winners or the critics' year. The first, "An Album a Day in 2027" (`store/events/album-a-day/`, 1 to 31 January), goes to review once 2.5.0 is live.
- A custom product page with Discover's picture first, for searches such as "new music releases" and "album recommendations".
