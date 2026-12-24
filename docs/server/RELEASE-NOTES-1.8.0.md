DRAFT: not released yet; delete this line before publishing.

# Flaccy Server 1.8.0

A cover you choose on one device shows on all of them.

## What changed

- **Album covers you choose travel between your devices.** Change an album's artwork on the iPhone, iPad, Mac or Linux and the others show it, also the ones you chose before the update. Go back to the original and they do too. Your devices need the version of Flaccy that comes with this release or a newer one.
- **Playlist covers reach Flaccy for Linux**, and the ones you choose there reach your other devices.
- **Room for more covers**: each person can keep 500 MB of chosen covers on the server, up from 50 MB.
- **A device you remove is gone from the list of devices** on the iPhone, iPad and Mac, where it used to stay.

## Install

- Windows 10 or 11, 64-bit: open PowerShell from the Start menu and paste `irm https://midgarcorp.cc/flaccy/server.ps1 | iex`. The same line updates it later.
- Mac: `brew install guitaripod/tap/flaccy-server` (Apple silicon and Intel).
- Arch Linux: `yay -S flaccy-server-bin`.
- Debian, Ubuntu, Raspberry Pi OS: the `.deb`. Fedora and openSUSE: the `.rpm`. Both add a system service that runs as the `flaccy` user.
- Docker: `ghcr.io/guitaripod/flaccy-server`, or the `docker-amd64.tar.gz` attached here (`gunzip -c file | docker load`) if the registry image is not up yet. Sharing on the local network from a container needs host networking.
- Anything else on Linux: the static `linux-x86_64` or `linux-aarch64` tarball, no libc needed.

Then run `flaccy-server setup` once; on Windows the installer does that. Verify downloads with `SHA256SUMS`. An existing install upgrades in place.

## Known limits

- On Windows setup asks to let your devices through Windows Firewall, and Windows wants an administrator's yes for that, once. Without it no other device can connect, except over Tailscale.
- The Windows programs are not signed. The line above installs them without a question; opened from a zip a browser downloaded, Windows asks first (More info, then Run anyway).
- Songs a device cannot play as they are, and lower qualities away from home, need ffmpeg: `winget install Gyan.FFmpeg` on Windows.
- A server on Linux does not keep its computer awake; one that sleeps cannot be reached.
- Syncing and Play On are part of Flaccy Pro on Apple devices; connecting, browsing and streaming are free, and Linux has all of it free.
- Keep `lan-key.der` with the data folder when you move the server. A new key means every device on the local network has to be added again.
- The macOS binaries are ad-hoc signed, not notarized. Homebrew installs them without a Gatekeeper prompt; a browser download needs `xattr -d com.apple.quarantine`.
