# Flaccy App Privacy label

Answers for App Store Connect, App Privacy section, for the iOS app and the Mac app (the two records answer the same). Apple does not expose this section through the API; `store/app-privacy.json` holds the same rows and is applied with `asc web privacy plan`, `apply` and `publish` (ops/runbooks/submissions-and-review.md). It matches `Resources/PrivacyInfo.xcprivacy`, `Platforms/mac/PrivacyInfo.xcprivacy` and the policy at https://midgarcorp.cc/legal/flaccy/privacy/ (source: `web/midgarcorp/src/content/legal/flaccy/privacy.html`, last updated 23 October 2026). The privacy policy URL on the app info (`store/metadata/*/app-info/*.json`) and the links in the descriptions move from the `mako.midgarcorp.cc` addresses to the midgarcorp.cc one with this release; `midgar listing` pushes them and, under the `metadata_edit` policy, only with the founder at a terminal. The old address redirects to the new one, because mako answers it with a 301.

## Top-level answers

- Do you or your third-party partners collect data from this app: Yes.
- Data used to track you: none. No data type is used for tracking. The apps ask for no tracking permission and `NSPrivacyTracking` is false with no tracking domains.
- Privacy policy URL: https://midgarcorp.cc/legal/flaccy/privacy/

## Data types collected

| Data type (Apple) | Linked to the user | Used to track | Purpose | What it is in Flaccy |
| --- | --- | --- | --- | --- |
| Identifiers, User ID | Yes | No | App Functionality | The random Midgar ID, kept in iCloud Keychain and shared with Midgar's other apps on the person's devices. It goes to `api.midgarcorp.cc` (the identity service) when it is created or joined, and authorizes the portal's "Your Midgar" panel. (New with this release.) |
| Identifiers, Device ID | Yes | No | App Functionality | The app reads no advertising identifier and no vendor identifier. MidgarKit's App Attest key id, per app and per device, stored with the Midgar ID when the ID is created or joined. App Store and TestFlight builds use App Attest's production environment whether or not the app has the App Attest entitlement (Apple, App Attest Environment entitlement), so released builds create it. The AI cleanup and Last.fm signing requests to `flaccy-api` also carry a random per-install UUID (`X-Device-ID`) that only counts daily requests. (New with this release.) |
| Usage Data, Product Interaction | No | No | Analytics | The anonymous More Apps card events (opened, shown, tapped) that the portal sends to `api.midgarcorp.cc/v1/signals` through MidgarKit's anonymous signals client, with no Midgar ID, device identifier or `Authorization` header. Reading "Your Midgar" sends no event. (New with this release.) Through the same anonymous client the app also counts which of its features are used in a week, whether the install is free, on a trial, paying or lapsed, how soon after installing its main use was first reached and which version of a screen under test was shown, and, held back for six to forty-eight hours and counted one fact at a time, what led up to a purchase or to a renewal being turned off. Each is a word from a fixed list; none carries an identifier. |
| Purchases, Purchase History | Yes | No | App Functionality | The App Store transactions of Flaccy Pro (yearly) and the lifetime unlocks, bought through MidgarStore with the Midgar ID as Apple's app account token and reported to the Midgar ledger. |
| User Content, Other User Content | No | No | App Functionality | The AI features send text (never audio) through `api.midgarcorp.cc/v1/flaccy` to the Claude model, which keeps nothing: metadata cleanup sends file and folder names and tags; lyric meanings send the song's title, artist, album and lyrics; Make a Playlist sends the person's sentence, each artist's name, genre, years and song counts, and the titles, artists, albums, years, lengths and loved marks of up to 300 candidate songs; Describe the Sound sends the person's sentence, the kind of device and output and the equalizer bands in use. Each request carries the per-install `X-Device-ID` only for the daily count. |
| Diagnostics, Crash Data | No | No | App Functionality | When the app crashes or freezes, MidgarKit sends one crash card to `api.midgarcorp.cc/v1/signals/diagnostics`: the kind of fault, the code addresses on the stack, the app build, the OS version and the device model, at most five a day. It holds no memory, no message text, no file path, no Midgar ID and no device identifier, and the request carries no `Authorization` header. A TestFlight or development build sends none, and turning Usage Counts off in the app's settings stops it. |
| Diagnostics, Performance Data | No | No | App Functionality | Daily numbers from MetricKit, sent as anonymous counts through the same signals client: how long the app takes to start, how long it stopped responding, the memory it used and how often the system ended it. Usage Counts turns them off too. |
| User Content, Customer Support | Yes | No | App Functionality | New with the bug board (MidgarKit 4.28.0, decision D70): what a person writes in Report a Bug, the answers they get, and whether they pressed Me Too on a known problem, sent to `api.midgarcorp.cc/v1/board` with the Midgar ID and only when the person sends it. Kept until the person deletes it, or a year after the last thing that happened in it. A copy goes to a private GitHub repository under an id of its own, without the Midgar ID, and to Anthropic's Claude only after the person said yes to that on the board. Publish it before the first version that has the board goes on sale. |
| User Content, Photos or Videos | Yes | No | App Functionality | New with the bug board: the pictures a person attaches to a report, up to four at a time, without their metadata, sent and kept like the report above and deleted after 180 days at the latest. The screenshot a person is asked about stays in memory unless they send it. |
| Diagnostics, Other Diagnostic Data | Yes | No | App Functionality | New with the bug board: the facts that go along with a report, shown to the person before they send it: the app's version and build, how it was installed, the system version, the device model, the language, the text size, the accessibility features in use, the kind of connection, Low Power Mode, what was bought in the app, how the person came to the page and, when they came from a crash's message, that crash's fingerprint. |

Everything else is "Data Not Collected".

## Data types answered "not collected", and why

- Contacts, Browsing History, Search History, Sensitive Info, Health & Fitness, Location, Financial Info: none.
- Contact Info: none. There is no account, no name and no email address.
- Other Diagnostic Data beyond what goes along with a report (row above): none. Only that, the crash cards and the daily performance numbers in the table leave the device; MetricKit's full reports never do. The log (`Library/Logs/flaccy.log`) and the crash and hang reports MetricKit hands the app (`Library/Logs/Diagnostics`) stay on the device and are never uploaded. Contact Support attaches them to an email the person writes and sends from their own mail app, where they can remove them first; that is a customer service request the person starts, which Apple's App Privacy answers leave out ("Optional disclosure", data collected only in a support request the user starts). MidgarSignals' MetricKit counts are still not collected.
- Other Data: none.
- Last.fm is optional: the person signs in with their own Last.fm account and the app sends scrobbles to Last.fm directly. Midgar receives only the signature request (the same track, artist and album text) and keeps nothing.

## Check before the label is entered

- Every call to Flaccy's server now goes through `api.midgarcorp.cc/v1/flaccy`; the legacy `flaccy-api.midgarcorp.cc` address is no longer used by this build, so the data collected is unchanged apart from the Midgar ID, the App Attest key id and the portal counts.
- Purchases go through MidgarStore (P2.16): each verified transaction carries the Midgar ID as app account token and goes to the Midgar ledger; Purchase History is linked.
- The Watch app has its own manifest and collects nothing: it does not use the Midgar ID, the gateway or the portal.

## Third-party SDK notes

- MidgarKit 4.3.1: `MidgarPortal` ships a manifest that declares Product Interaction for Analytics, not linked, matching the row above. `MidgarCore` (identity, HTTP, logging, signals) ships none and uses no required-reason API beyond the ones listed below. Anonymous signals send nothing else: MetricKit collection is not started.
- Cloudflare: hosts the gateway (`api.midgarcorp.cc`) and the services behind it, including Flaccy's worker, and may keep standard request logs (IP address) for a limited time; IP address is not a data type in the label.
- Anthropic: answers the AI requests that Flaccy's worker forwards (metadata cleanup, lyric meanings, Make a Playlist and Describe the Sound).

## Required-reason APIs (in the manifest, not in the label)

- UserDefaults `CA92.1` (own settings), file timestamp `C617.1` (documents the person imports; the Mac also `3B52.1` for the music folder the person chose), system boot time `35F9.1` (the equalizer's render clock), disk space `E174.1` (the free-space check before an import).
