# Flaccy Server 1.5.0

Your server now finds what your music files leave out (album covers, years, genres, artist photos and lyrics) once, for every device you connect to it.

## What changed

- **Covers, years and genres, looked up once.** In the background the server asks MusicBrainz, the Cover Art Archive and Deezer about every album that lacks a cover, a year or a genre, and keeps what it finds in its library. Every app gets it through the calls it already makes: `getCoverArt`, `getAlbum` and the song details. Flaccy on iPhone, iPad, Mac and Linux stops looking these up on its own for the server's songs, so a library is looked up once however many devices play it. Each album is matched to its MusicBrainz release group, so its year is the year it first came out, and its genre is one MusicBrainz counts as a genre, never a stray tag.
- **Artist photos.** Each artist gets a photo from Deezer, served by `getCoverArt` for the artist and by `getArtistInfo2`, so Subsonic apps that show artist pictures get them too.
- **Lyrics for every song, before you play it.** The server reads lyrics kept beside a song (`.lrc`) or in its tags, and looks up the rest on LRCLIB, synced where LRCLIB has timings. `getLyricsBySongId` answers with them, and Flaccy asks the server first. A song nobody has looked up yet is looked up the moment a device asks.
- **See what it did.** The server's page in Flaccy shows how many songs, covers and lyrics it holds for you, and whether it is still looking. `flaccy-server status` prints the same.
- Each source is asked at the pace it allows. After a run of failures the server rests and tries again later, longer each time, and it does not ask again about something it found missing for about a month.

## Privacy

Only album, artist and song names are sent, and only to the sources named above. Your music never leaves your machine. To turn the lookups off, put `online_lookups = false` in `config.toml`. Lyrics kept beside your songs are still served.

## Install

- Mac: `brew install guitaripod/tap/flaccy-server` (Apple silicon and Intel).
- Arch Linux: `yay -S flaccy-server-bin`.
- Debian, Ubuntu, Raspberry Pi OS: the `.deb`. Fedora and openSUSE: the `.rpm`. Both add a system service that runs as the `flaccy` user.
- Docker: `ghcr.io/guitaripod/flaccy-server`, or the `docker-amd64.tar.gz` attached here (`gunzip -c file | docker load`) if the registry image is not up yet. Sharing on the local network from a container needs host networking.
- Anything else on Linux: the static `linux-x86_64` or `linux-aarch64` tarball, no libc needed.

Then run `flaccy-server setup` once. Verify downloads with `SHA256SUMS`. An existing install upgrades in place, and the first lookups start on their own.

## Known limits

- A big library takes a while the first time: about one album every two seconds, and the lyrics of about two songs a second.
- Measuring loudness needs `ffmpeg` on the server's `PATH`.
- Keep `lan-key.der` with the data folder when you move the server. A new key means every device on the local network has to be added again.
- Easy mode is the only mode; `household` mode is refused at start.
- No Windows service: `setup` tells you to run `flaccy-server serve` yourself.
- The macOS binaries are ad-hoc signed, not notarized. Homebrew installs them without a Gatekeeper prompt; a browser download needs `xattr -d com.apple.quarantine`.
- Syncing across Apple devices is part of Flaccy Pro; connecting, browsing and streaming are free.
