# Flaccy Server 1.10.0

DRAFT: delete this line when the release is approved.

Your server now knows how fast every song is, in which key, and how much energy it has, and can write it into your files.

## What changed

- **Tempo, key and energy for every song.** The server hears them in the same background pass that measures loudness for Sound Check, on your own computer, without an AI model and without sending anything. Any OpenSubsonic player that reads `bpm` gets the tempo; the key and the energy come as `flaccyKey` and `flaccyEnergy`. Where the beat or the key is in doubt, a song has none. The first pass after the update decodes your whole library once.
- **`flaccy-server tag write` puts it into your FLAC and MP3 files** for every other player: BPM, key, energy, ReplayGain, and a year and genre where a file has none. It never changes a tag that is there, checks after every file that the sound is still the same, and `flaccy-server tag undo` takes it all out again. If a torrent client shares some of your files, pass `--skip-list` with their paths: it cannot share a file whose tags have changed.
- **Measuring is up to four times as fast**, still at the lowest priority.

## Install

- Windows 10 or 11, 64-bit: open PowerShell from the Start menu and paste `irm https://midgarcorp.cc/flaccy/server.ps1 | iex`. The same line updates it later.
- Mac: `brew install guitaripod/tap/flaccy-server` (Apple silicon and Intel).
- Arch Linux: `yay -S flaccy-server-bin`.
- Debian, Ubuntu, Raspberry Pi OS: the `.deb`. Fedora and openSUSE: the `.rpm`. Both add a system service that runs as the `flaccy` user.
- Docker: `ghcr.io/guitaripod/flaccy-server`, or the `docker-amd64.tar.gz` attached here (`gunzip -c file | docker load`) if the registry image is not up yet. Sharing on the local network from a container needs host networking.
- Anything else on Linux: the static `linux-x86_64` or `linux-aarch64` tarball, no libc needed.

Then run `flaccy-server setup` once; on Windows the installer does that. Verify downloads with `SHA256SUMS`. An existing install upgrades in place.

## Known limits

- The Apple TV lists servers on its own network. One that is only on Tailscale is reached by typing its name or address, with Tailscale on the Apple TV as well.
- On Windows setup asks to let your devices through Windows Firewall, and Windows wants an administrator's yes for that, once. Without it no other device can connect, except over Tailscale.
- The Windows programs are not signed. The line above installs them without a question; opened from a zip a browser downloaded, Windows asks first (More info, then Run anyway).
- Songs a device cannot play as they are, and lower qualities away from home, need ffmpeg: `winget install Gyan.FFmpeg` on Windows.
- A server on Linux does not keep its computer awake; one that sleeps cannot be reached.
- Syncing and Play On are part of Flaccy Pro on Apple devices; connecting, browsing and streaming are free, and Linux has all of it free.
- Keep `lan-key.der` with the data folder when you move the server. A new key means every device on the local network has to be added again.
- The macOS binaries are ad-hoc signed, not notarized. Homebrew installs them without a Gatekeeper prompt; a browser download needs `xattr -d com.apple.quarantine`.
