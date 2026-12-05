# Flaccy Server 1.4.0

Your server now measures how loud every song is, so songs you stream play at an even level from their first second.

## What changed

- **Sound Check for your whole library.** In the background, at the lowest priority, the server measures each song's loudness once with ffmpeg and remembers it across restarts. New songs are measured soon after a scan finds them. Every song is answered with OpenSubsonic `replayGain` (track gain against −18 LUFS, and the peak), so Flaccy on iPhone, iPad, Mac and Linux plays a streamed song at the Sound Check level without downloading it first. A level a device measured from its own copy still wins. Other Subsonic apps that read `replayGain` get the same levels. Without ffmpeg on the server, songs play as before and `flaccy-server doctor` says what to install.
- **Your edits follow you.** Get Info changes, an album's year and genre, smart playlists and a song's start and stop times now sync between Flaccy devices through the server. This needs no server change, so older servers carry them too.

## Install

- Mac: `brew install guitaripod/tap/flaccy-server` (Apple silicon and Intel).
- Arch Linux: `yay -S flaccy-server-bin`.
- Debian, Ubuntu, Raspberry Pi OS: the `.deb`. Fedora and openSUSE: the `.rpm`. Both add a system service that runs as the `flaccy` user.
- Docker: `ghcr.io/guitaripod/flaccy-server`, or the `docker-amd64.tar.gz` attached here (`gunzip -c file | docker load`) if the registry image is not up yet. Sharing on the local network from a container needs host networking.
- Anything else on Linux: the static `linux-x86_64` or `linux-aarch64` tarball, no libc needed.

Then run `flaccy-server setup` once. Verify downloads with `SHA256SUMS`. An existing install upgrades in place.

## Known limits

- Measuring needs `ffmpeg` on the server's `PATH`. A big library takes a while the first time; a song not measured yet plays at its own level until it is.
- Keep `lan-key.der` with the data folder when you move the server. A new key means every device on the local network has to be added again.
- Easy mode is the only mode; `household` mode is refused at start.
- No Windows service: `setup` tells you to run `flaccy-server serve` yourself.
- The macOS binaries are ad-hoc signed, not notarized. Homebrew installs them without a Gatekeeper prompt; a browser download needs `xattr -d com.apple.quarantine`.
- Syncing across Apple devices is part of Flaccy Pro; connecting, browsing and streaming are free.
