# Flaccy Server 1.7.1

Your library stays when the drive with the music does not. And years and genres come from the tags in your own songs.

## What changed

- **An unplugged drive no longer empties the library.** The music, your loves, play counts and playlists wait for it, and within seconds of its return the songs play again. Until now a drive that was away while the server looked could cost all of it: when it started, when a network drive dropped out halfway through a scan, or when some program had put a single song where the drive belongs.
- **A folder the server may not read keeps its songs**, and `flaccy-server doctor` names the folder, the cause and the missing drive.
- **New music is noticed again.** One folder nobody may open, such as the `lost+found` of every ext4 drive, kept the server from hearing of new songs in all the others, and after a drive had been unplugged it heard of none. A network drive, which tells nobody about new files, is looked through once an hour.
- **A library you are still copying in shows up from its first songs on**, after 15 seconds instead of at the end.
- **Years and genres come from the tags in your songs.** They used to come from online lookups alone. What you set in Get Info stays as you set it, and a lookup only fills what the tags leave open. The songs you have are read again once, in the background.
- **Other apps can browse by genre**: `getGenres` and `getSongsByGenre` answer now, and every album and song names its genres one by one. A tag such as `Pop; Rock` counts for both, and RnB, R'n'B and R&B are one genre.
- **A song whose tags you changed shows the new ones after the first scan**, also when the server was storing something else at that moment.

## Install

- Windows 10 or 11, 64-bit: open PowerShell from the Start menu and paste `irm https://midgarcorp.cc/flaccy/server.ps1 | iex`. The same line updates it later.
- Mac: `brew install guitaripod/tap/flaccy-server` (Apple silicon and Intel).
- Arch Linux: `yay -S flaccy-server-bin`.
- Debian, Ubuntu, Raspberry Pi OS: the `.deb`. Fedora and openSUSE: the `.rpm`. Both add a system service that runs as the `flaccy` user.
- Docker: `ghcr.io/guitaripod/flaccy-server`, or the `docker-amd64.tar.gz` attached here (`gunzip -c file | docker load`) if the registry image is not up yet. Sharing on the local network from a container needs host networking.
- Anything else on Linux: the static `linux-x86_64` or `linux-aarch64` tarball, no libc needed.

Then run `flaccy-server setup` once; on Windows the installer does that. Verify downloads with `SHA256SUMS`. An existing install upgrades in place.

## Known limits

- The first start after the update reads the tags of the whole library once more, in the background. Everything plays meanwhile; years and genres fill in as it goes.
- On Windows setup asks to let your devices through Windows Firewall, and Windows wants an administrator's yes for that, once. Without it no other device can connect, except over Tailscale.
- The Windows programs are not signed. The line above installs them without a question; opened from a zip a browser downloaded, Windows asks first (More info, then Run anyway).
- Songs a device cannot play as they are, and lower qualities away from home, need ffmpeg: `winget install Gyan.FFmpeg` on Windows.
- A server on Linux does not keep its computer awake; one that sleeps cannot be reached.
- Syncing and Play On are part of Flaccy Pro on Apple devices; connecting, browsing and streaming are free, and Linux has all of it free.
- Keep `lan-key.der` with the data folder when you move the server. A new key means every device on the local network has to be added again.
- The macOS binaries are ad-hoc signed, not notarized. Homebrew installs them without a Gatekeeper prompt; a browser download needs `xattr -d com.apple.quarantine`.
