<p align="center">
  <h1 align="center">flaccy</h1>
  <p align="center">The player for the music you own: iPhone, iPad, Apple Watch, Mac, Apple TV and Linux, with a free home server that keeps them in sync.</p>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/iOS%2018.6+-blue?logo=apple" alt="iOS">
  <img src="https://img.shields.io/badge/iPadOS%2018.6+-blue?logo=apple" alt="iPadOS">
  <img src="https://img.shields.io/badge/watchOS%2011+-blue?logo=apple" alt="watchOS">
  <img src="https://img.shields.io/badge/macOS%2026+-blue?logo=apple" alt="macOS">
  <img src="https://img.shields.io/badge/tvOS%2018+-blue?logo=apple" alt="tvOS">
  <img src="https://img.shields.io/badge/Linux%20(GTK4)-yellow?logo=linux&logoColor=white" alt="Linux">
  <img src="https://img.shields.io/badge/Last.fm-red?logo=lastdotfm" alt="Last.fm">
</p>

<p align="center">
  <img src="screenshot.png" alt="flaccy" width="100%">
</p>

Point flaccy at your music. It plays FLAC, ALAC, WAV, AIFF, MP3 and AAC gaplessly, and Ogg Vorbis and Opus too on current iOS and macOS, cleans up messy folder and file names with an AI pass (through the flaccy-api proxy, no key needed), and fills in artwork and metadata from Last.fm and Apple Music. No account, no upload, no streaming subscription.

## Platforms

| Platform | What it is | Get it |
|---|---|---|
| **iPhone + Apple Watch** | The full app, with a standalone Watch player that plays offline through AirPods | [App Store](https://apps.apple.com/app/id6787493695) |
| **iPhone Duo** | The same app across both displays: open, your library sits beside Now Playing once music plays and every page meets the fold; like a book, lyrics or the queue take the facing page; like a laptop, the cover and lyrics sit above the controls; closed, the full player, upright or on its side | [App Store](https://apps.apple.com/app/id6787493695) |
| **iPad** | The same app with a sidebar, Now Playing and Up Next in a column beside it, keyboard shortcuts, the menu bar, pointer support and drag and drop; one purchase with iPhone | [App Store](https://apps.apple.com/app/id6787493695) |
| **Mac** | Native AppKit app with Liquid Glass, folder watching and a menu bar player; one purchase covers iPhone, iPad, Watch, Mac and Apple TV | [Mac App Store](https://apps.apple.com/app/id6787493695) |
| **Apple TV** | Your library on the big screen, streamed from your own Flaccy Server: Home, albums, artists, playlists, songs and search, synced lyrics beside the cover, Up Next and Play On, all from the remote; nothing to type to connect; one purchase with iPhone | [App Store](https://apps.apple.com/app/id6787493695) |
| **Linux** | Native GTK4/libadwaita app with GStreamer, MPRIS and the same library, lyrics and equalizer; free | `yay -S flaccy-bin` or `curl -fsSL https://raw.githubusercontent.com/guitaripod/flaccy/master/linux/get-flaccy.sh \| sh` |
| **Flaccy Server** | Free, GPL home server for the computer that holds your music, reached over Tailscale | [Setup guide](https://midgarcorp.cc/flaccy/server): `irm https://midgarcorp.cc/flaccy/server.ps1 \| iex` on Windows, `brew install guitaripod/tap/flaccy-server`, `yay -S flaccy-server-bin`, `.deb`/`.rpm`, Docker, or Share this Mac's library in Flaccy for Mac |

## Features

- **Flaccy Server.** Your computer becomes the home for playlists, loves and listening history, and streams its library to every device over your own Tailscale network. A new iPhone app asks where your music is and connects with one scan; an Apple TV finds the server by itself and shows four digits you allow on another device; the Mac can share its own library without a terminal. The server and the Linux app are free; on Apple devices playing from it and syncing are part of the trial and Flaccy Pro.
- **Play On.** Move what's playing to any of your devices with its queue and place, or control one from another: play and pause, seek, volume, shuffle, repeat, the sleep timer and Up Next, through your own Flaccy Server. One press on Play Here takes over what another device plays, from the app, Siri, Shortcuts, Control Center, Handoff, the Mac's menus or a widget, and the Apple Watch works every device from the wrist. iPhone, iPad, Mac, Apple TV, Apple Watch and Linux.
- **Home** opens where you left off: Continue, Jump Back In, mixes built from your own listening (Heavy Rotation, Crate Dig, On Repeat, Rediscover, Tonight's Spin, Library Radio) and On This Day. Every section can be reordered or hidden.
- **Discover.** The music you don't have yet: an album a day picked from what you play, new records by your artists, what is missing from your shelves, and the world's releases, charts, prize winners and critics' picks, more than 30,000 albums in all. Every album has a page with its score, half a minute of each song, its credits and its story; Get It shows the places that have it, and the Wantlist lets it go once you own it. What is picked for you is worked out on your device. iPhone, iPad, Mac and Linux, and in small on Apple Watch.
- **Playback.** Gapless across every format, codec and bit-depth badges, history-aware shuffle, endless autoplay from your own library, sleep timer, AirPlay, queue kept across launches, lock-screen and MPRIS controls.
- **Behind the Song.** Swipe up on the player, or press ⇧⌘N on the Mac and Ctrl+Shift+N on Linux, for the story of the song playing: live lyrics, your plays and your years with it, the signal path from the file to your output, the artist, the credits and what plays next. iPhone, iPad, Mac and Linux.
- **CarPlay.** Shuffle My Music, Library Radio, Jump Back In, Made for You and Recently Added, your albums, artists and playlists (smart playlists too) and the Now Playing screen with shuffle, repeat and Up Next, on the car's screen. iPhone.
- **Equalizer.** Drag the curve or use up to ten parametric filters, 16 presets you can audition before keeping, AutoEq and Equalizer APO import, one profile per output, automatic headroom, bit-perfect when flat. iPhone, Mac and Linux.
- **Sidebar on iPhone.** A swipe from the left, or the button on each tab's first screen, brings the iPad's sidebar to the iPhone: the song in hand, Home, Recap, Search, Discover, every Library view, your playlists, the Equalizer, Make a Playlist, Wi-Fi transfer, Settings and your Flaccy Server at a glance.
- **Library.** Albums, songs, artists and playlists with quick filters, Most Played over any range, Hide Song for the track you never want to hear (its file stays, and only your account on a shared server loses it), folder watching on the Mac and Linux, and remote libraries from OpenSubsonic servers such as Navidrome.
- **Last.fm.** Scrobbling with an offline queue, your listening history in Stats, charts, a listening clock, Recap and Year in Music cards. **Share Chart** turns your top artists, albums or tracks, a cover collage or the period at a glance into a story or post image and a short flaccy.link page, on every client.
- **Synced lyrics** that fill word by word when the lyrics are word-timed, with per-song timing offsets and tap-to-seek. **Share Lyrics** turns chosen lines into a short video over the song itself, or a still card, in four templates and four sizes.
- **Stations and sharing.** Stations from any song or artist, and sharing through Flaccy’s own flaccy.link page.
- **Linux extras.** Music videos locked to your own audio, and Downloads from YouTube, SoundCloud and Bandcamp via `yt-dlp`.
- **Adaptive design.** The Mac and Linux apps retint to the cover that is playing; Liquid Glass on the Mac, a theme engine on Linux.

## Repository layout

```
App/ Features/ Resources/   iOS app (programmatic UIKit, MVVM), shared with the Mac where not excluded
Platforms/mac/              macOS app (AppKit)
Platforms/watch/            watchOS app (SwiftUI)
Platforms/tv/               tvOS app (UIKit), playing from a Flaccy Server
Core/FlaccyCore/            shared Swift package: library scanning, playback engine, models
Core/FlaccyServerCore/      the server's sync core, bound to Swift with UniFFI (Rust in linux/server-core)
Core/FlaccyServerEmbed/     the embedded server behind Share this Mac's library
linux/                      Linux app (Rust, GTK4, GStreamer), server/, server-core/ and their packaging
docs/server/                Flaccy Server protocol, experience and release notes
Tests/                      unit and UI tests
project.yml                 XcodeGen spec; flaccy.xcodeproj is generated and gitignored
```

## Build

Apple (Xcode 27, Rust from rustup):

```
cp App/Secrets.swift.example App/Secrets.swift   # optional Last.fm API key; requests are signed by flaccy-api
scripts/server-core/build.sh                      # FlaccyServerCore XCFramework
scripts/server-core/build-embed.sh                # FlaccyServerEmbed XCFramework (Mac)
xcodegen generate && open flaccy.xcodeproj
```

Linux (Rust 1.85+, GTK 4.18+, libadwaita 1.7+, GStreamer with `gst-libav` for AAC and ALAC):

```
cd linux && cargo build --release && ./install.sh
```

`yt-dlp` and `ffmpeg` are optional, for Downloads, music videos and Share Lyrics video. More in [linux/README.md](linux/README.md) and [docs/server/GUIDE.md](docs/server/GUIDE.md).

## License

GPL-3.0-only
