# Flaccy 2.1.1: store baseline and targets per language

2.1.1 carries the work held back from 2.1.0 (the list-row badge fix, German polish, sorting in the reader's alphabet, decimal commas) and rewrites the listing in the ten languages that still had the first listing of October: German (done first, 2026-11-30), Spanish, Portuguese (Brazil), French, Italian, Polish, Japanese, Korean and both Chinese. Their name was the bare word "Flaccy" and their description predated the equalizer, the trial terms and Flaccy Server, with an empty "honest about audio" heading in several. The other eleven languages (English, the four Nordic ones, Arabic, Indonesian, Russian, Thai, Turkish, Vietnamese) already named the app with its search words and are unchanged.

The Spanish (Spain) listing is also what every Latin American storefront shows: Apple lists Spanish (Mexico) as their language, and with no es-MX localization the store falls back to es-ES (checked with the iTunes lookup API for MX, AR, CO, CL and PE on 2026-11-30).

## Baseline before 2.1.1

App Store Discovery and Engagement Standard, daily instances in `~/.local/share/midgar/apple/raw/analytics/engagement/6787493695` on arch (each instance restates three days; take each date from its newest instance), 2026-11-09 to 2026-11-27, iPhone and iPad only, unique counts. First downloads from the App Downloads Standard instances beside them, 2026-11-10 to 2026-11-27.

| Storefronts (listing they see) | Impressions | Page views | First downloads | Page views per impression | Search page views per search impression |
|---|---|---|---|---|---|
| Latin America (es-ES, bare name) | 1,008 | 26 | 5 | 2.6% | 1.2% |
| Brazil and Portugal (pt-BR, bare name) | 478 | 18 | 3 | 3.8% | 0.7% |
| Japan (bare name) | 210 | 20 | 3 | 9.5% | 2.2% |
| China, Taiwan, Hong Kong (bare name) | 300 | 57 | 13 | 19.0% | 10.0% |
| Korea (bare name) | 17 | 0 | 0 | 0% | 0% |
| Germany, Austria, Switzerland (bare name) | 135 | 39 | 2 | 28.9% | 12.7% |
| United States (en-US) | 810 | 128 | 17 | 15.8% | 6.1% |
| Other English storefronts | 651 | 94 | 24 | 14.4% | 7.3% |
| Arabic, Indonesian, Russian, Thai, Turkish, Vietnamese storefronts | 561 | 63 | 15 | 11.2% | 5.2% |

Mexico alone had 853 iPhone and iPad search impressions and 8 search page views: Flaccy shows up for its Spanish keywords and almost nobody taps a result called "Flaccy" over "Reproductor de música local". Germany is the opposite: people open the page (28.9%) and leave it (2 downloads from 39 page views, against 13% in the US).

Search ranks on 2026-11-30 (`tools/store/search_probe.py`, first page only): absent for "flac" in every storefront probed (US, MX, ES, BR, FR, IT, PL, JP, KR, TW, DE, TR, RU), 10th in China; "flac player" 9th US, 11th GB, 10th IN, 9th DE; "reproductor flac" 9th ES and absent MX; "lettore flac" 6th IT; absent for "player flac" BR, "lecteur flac" FR, "ハイレゾ" JP, "음악 플레이어" KR. Flacbox, which leads almost every query, names itself in each language ("Reproductor de Música", "Reprodutor de Música", "Lecteur de Musique", "ミュージックプレーヤー").

## Targets for the four weeks after release

- Latin America search page views per search impression from 1.2% to 4% or more; Brazil from 0.7% to 3% or more; Japan from 2.2% to 5% or more.
- German page views to first downloads from 5% to 12% or more.
- First page for "reproductor flac" (MX), "player flac" (BR), "lecteur flac" (FR) and "flac" (JP, KR, TW), and "lettore flac" (IT) in the top three.

## How to read it again

- Rerun the probe: `tools/store/search_probe.py 6787493695 "mx:reproductor flac" "br:player flac" "fr:lecteur flac" "it:lettore flac" jp:flac kr:flac tw:flac "es:reproductor flac" "de:flac player"`.
- Sum the engagement and download instances the same way for the four weeks from the release day, grouping territories as in the table.
- Still English only and worth a set of their own if these targets hold: the Mac screenshots in every language (Desktop is about a third of Flaccy's impressions in the US, China, Japan and Germany), and a Spanish (Mexico) localization that would give Latin America its own keywords.
