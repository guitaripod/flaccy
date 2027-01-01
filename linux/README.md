# Flaccy for Linux

Lossless music player: GTK4/libadwaita, gapless GStreamer playback, MPRIS, Last.fm scrobbling. Free and GPL.

- **Home** opens where you left off, with mixes built from your own listening, Library Radio and On This Day; Customize Home reorders or hides any of it.
- **Equalizer** (Ctrl+E): drag the curve or use up to ten parametric bands, 16 presets you hover to hear, AutoEq and Equalizer APO import, a profile per output; untouched audio when off or flat.
- **Artwork editor** (right-click an album → Edit Artwork…): frame any cover from a file, the clipboard, a drop, the album's own images or a search of Apple Music, Deezer and the Cover Art Archive.
- **Lyrics** from lrclib or `.lrc`/`.elrc` files, filling word by word when word-timed, with per-song timing offsets. Flaccy fetches the lyrics of your whole library in the background (Preferences, Prepare Ahead, can be turned off) and asks again about songs lrclib could not answer for, so they are already there when a song plays. **Share Lyrics** saves a short video of chosen lines over the song (needs `ffmpeg`) or a still card. **Floating Lyrics** (the corner of the lyrics, or Ctrl+Alt+L) keeps the words in a small window over your other apps; whether it opens by itself when you leave Flaccy, lets clicks through and how solid its background is are in Preferences → Lyrics.
- **Flaccy Server** (Preferences → Servers → Add Flaccy Server): open the `flaccy://server` link or type the address and code the server printed; playlists, loves and history sync for free, and its music joins your library. See the [setup guide](https://midgarcorp.cc/flaccy/server).
- **Other servers**: add an OpenSubsonic server such as Navidrome; its songs stream through a local cache (2 GB by default) so gapless playback and the equalizer still work, and Download keeps any of them on this computer.
- **Music videos** in Now Playing, on by default and one switch away in Preferences → Music Videos: the official video, streamed and locked to your own audio within a frame or two, opening out of the cover as it starts; a song with no video, or videos turned off, keeps its cover and lyrics, and Now Playing's options turn one song's video off for good. Needs `yt-dlp`; a local Ollama model breaks ties when choosing the video.
- **Comments** (Now Playing → Comments): the video's YouTube comments beside the song, top or newest first, and Moments, the comments that name a time ("2:05 this part") in the order the song reaches them; a time is a link that plays your file from that moment of the video.
- **Downloads** (Ctrl+D): paste a YouTube, SoundCloud or Bandcamp link and get tagged audio in your library. Needs `yt-dlp` and `ffmpeg`.
- **Themes** (Preferences → Appearance) change the whole app, not only its colors: six ship with it, from the adaptive look that retints to what is playing to a green-screen terminal, a jukebox and a wall of covers, each with color schemes and variants. Albums show as a grid, a wall, a list with the selected album beside it, or a carousel. Cover size and shape, corners and font are yours to set over any theme, and a theme of your own is a folder with a `theme.toml` and a `style.css` that Flaccy reloads as you save ([how to make one](data/themes/README.md)).

Flaccy for Linux is free. The same Flaccy runs on iPhone, Apple Watch and Mac ([App Store](https://apps.apple.com/app/id6787493695)); connect them all to Flaccy Server and your playlists, loves and plays follow you between this computer and your phone (on the Apple side that sync is part of Flaccy Pro).

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/guitaripod/flaccy/master/linux/get-flaccy.sh | sh
```

Installs to `~/.local` (no sudo). x86_64, glibc ≥ 2.39, GTK ≥ 4.18 and libadwaita ≥ 1.7: Ubuntu 25.04+, Fedora 42+, Debian 13+, current Arch. Ubuntu 24.04 LTS, Linux Mint 22, Pop!_OS 24.04 and Fedora 41 ship an older libadwaita that Flaccy cannot start on, and the installer stops there instead of installing. On musl-based distros, build from source. Requires system GTK4, libadwaita, and GStreamer:

- Arch: `sudo pacman -S gtk4 libadwaita gstreamer gst-plugins-base gst-plugins-good gst-libav`
- Debian/Ubuntu: `sudo apt install libgtk-4-1 libadwaita-1-0 libgstreamer-gl1.0-0 gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-libav`
- Fedora: `sudo dnf install gtk4 libadwaita gstreamer1 gstreamer1-plugins-base gstreamer1-plugins-good gstreamer1-plugin-libav`

`gst-libav` plays AAC, M4A, ALAC and AIFF. Without it those songs are passed over, and Flaccy names the package to install. `flaccy --doctor` lists what is missing with the command that brings it, and the installer runs it for you. Optional: `ffmpeg` for Share Lyrics video export.

### Arch (AUR)

```sh
yay -S flaccy-bin
```

## Build from source

```sh
cd linux
cargo build --release
./install.sh
```

Requires Rust 1.85+, gtk4/libadwaita/gstreamer development headers. The app icon and the other pictures are kept in Git LFS: install `git-lfs` before you clone, or run `git lfs pull` afterwards.

Last.fm scrobbling needs the public API key at build time. Either export `FLACCY_LASTFM_KEY`, or drop it in `~/.config/flaccy/build-keys.env` (`FLACCY_KEYS_FILE` overrides the path) so every local build picks it up without the key ever touching the working copy:

```sh
FLACCY_LASTFM_KEY=<32 hex>
```

There is no secret to build with: requests are signed by flaccy-api (`POST /v1/lastfm/sign`, keyed by an anonymous device id kept in `~/.config/flaccy/device-id`), so scrobbling needs network access to it.

Without the key, or with anything but a real 32-character hex key, the app works and the scrobbling UI is hidden.

## Uninstall

```sh
curl -fsSL https://raw.githubusercontent.com/guitaripod/flaccy/master/linux/get-flaccy.sh | sh -s -- --uninstall
```

(or `./install.sh --uninstall` from a source checkout / extracted tarball; `pacman -R flaccy-bin` for the AUR package)

## How it's built

Flaccy is built by agentic engineering: I design and direct every part of it, and the code is generated under that direction. A change ships only after the Swift and Rust test suites and scripted drills that drive the real app (gapless hand-offs, the equalizer, server sync) pass, and Flaccy Server also has to get through a long soak test.

## License

GPL-3.0-only. See [LICENSE](LICENSE).
