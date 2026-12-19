# Flaccy Server 1.6.0

Play On: move what's playing from one of your devices to another, and work every control of one from any other, through your own server.

## What changed

- **Play On.** Flaccy on iPhone, iPad, Mac and Linux lists your other devices and what each one plays. Choose one and the music moves there with its queue, its place in the song, shuffle and repeat, and this device becomes its remote: play and pause, next and previous, seek, volume, shuffle, repeat, the sleep timer, Up Next, and anything you pick in your library starts there. Each control shows at once and reaches the other device within a fraction of a second.
- The server relays what each device plays, its volume, shuffle, repeat and what plays next (the `now` object of a presence frame, up to 16 KiB), and lists `playon` among its features. It keeps nothing of it: when a device goes offline, what it played is forgotten.

## Install

- Mac: `brew install guitaripod/tap/flaccy-server` (Apple silicon and Intel).
- Arch Linux: `yay -S flaccy-server-bin`.
- Debian, Ubuntu, Raspberry Pi OS: the `.deb`. Fedora and openSUSE: the `.rpm`. Both add a system service that runs as the `flaccy` user.
- Docker: `ghcr.io/guitaripod/flaccy-server`, or the `docker-amd64.tar.gz` attached here (`gunzip -c file | docker load`) if the registry image is not up yet. Sharing on the local network from a container needs host networking.
- Anything else on Linux: the static `linux-x86_64` or `linux-aarch64` tarball, no libc needed.

Then run `flaccy-server setup` once. Verify downloads with `SHA256SUMS`. An existing install upgrades in place.

## Known limits

- Play On needs the Flaccy apps that know it on both devices. With an older server, devices still see each other and every control works, but another device's volume, shuffle, repeat and Up Next are not shown.
- The Apple Watch is not a Play On device yet.
- An iPhone or iPad leaves the list about half a minute after it is paused in the background, when iOS suspends it; it comes back when Flaccy opens again.
- Play On, like syncing, is part of Flaccy Pro on Apple devices; connecting, browsing and streaming are free, and Linux has all of it free.
- Keep `lan-key.der` with the data folder when you move the server. A new key means every device on the local network has to be added again.
- The macOS binaries are ad-hoc signed, not notarized. Homebrew installs them without a Gatekeeper prompt; a browser download needs `xattr -d com.apple.quarantine`.
