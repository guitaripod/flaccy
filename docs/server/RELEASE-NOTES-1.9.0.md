# Flaccy Server 1.9.0

Flaccy for Apple TV can join your server without typing anything.

## What changed

- **A device can ask to join.** An Apple TV finds the server on your network and shows four digits; Flaccy on your iPhone, iPad, Mac or Linux computer asks whether to let it in. Check the digits, choose Allow, and it plays. With no other device at hand, `flaccy-server device waiting` lists who asks and `flaccy-server device allow 4821` lets it in.
- **The server announces itself on your network** over Bonjour while it shares there (`lan = true`), with its name and its addresses on that network. The Tailscale address is never announced; a device learns it once it is in, so it keeps playing when it moves.
- **A removed device no longer locks its address out.** Its old token used to count as a guess, so a device you removed could keep the others behind the same router waiting for ten minutes.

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
