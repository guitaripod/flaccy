# Flaccy Server 1.7.0

Flaccy Server runs on Windows. And it files music the way you would: artists under their whole name, a soundtrack as one album, the cover that lies beside the songs.

## What changed

- **Windows 10 and 11.** One line in PowerShell installs it for your account, no administrator needed, and leads through setup: the folder with your music, then a code to scan with Flaccy. From then on it starts when you sign in, without a window, and starts again by itself if it ever fails. **Flaccy Server** in the Start menu shows a code for another device; Settings removes it again.
- **The computer stays awake while a device plays from it**, on Windows and on a Mac. It used to go to sleep after a few minutes nobody touched it, and the music stopped with it.
- **Artists keep their whole name.** Simon & Garfunkel were filed as Simon, and Earth, Wind & Fire as Earth, Wind. Your devices take the right names over at their next sync.
- **A soundtrack or compilation by many performers is one album**, filed under Various Artists or whoever the release credits, and albums titled in signs, like Ed Sheeran's ÷ and +, are no longer one and the same. The discs of a set are told apart when only the file names number them: 203 is song 3 of disc 2.
- **Covers.** A `cover.jpg` or `folder.jpg` beside the songs is shown, and so is a picture inside a song that calls itself something other than a front cover. A cover, photo or text found online is used only when both the title and the artist agree.
- **Recycle bins and thumbnails stay out of the library**: `$RECYCLE.BIN`, and a Synology's or QNAP's `#recycle`, `@Recycle` and `@eaDir`.
- `flaccy-server service start`, `stop`, `restart` and `remove` drive the background service with the same words on every system, and a start or restart says whether the server answers.
- `setup` and `doctor` notice when the server that answers on the port is somebody else's: another account's on the same computer, or one an app runs.
- A device that sends more than the server takes now always gets the answer that says so, instead of a broken connection.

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
- Names are put right at once and a cover beside the songs at the next scan, but the server reads the inside of a song it already knows only when its file changes: a cover it missed in there shows then.
- Syncing and Play On are part of Flaccy Pro on Apple devices; connecting, browsing and streaming are free, and Linux has all of it free.
- Keep `lan-key.der` with the data folder when you move the server. A new key means every device on the local network has to be added again.
- The macOS binaries are ad-hoc signed, not notarized. Homebrew installs them without a Gatekeeper prompt; a browser download needs `xattr -d com.apple.quarantine`.
