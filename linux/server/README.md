# flaccy-server

flaccy-server turns one person's music folder into an OpenSubsonic server. It
indexes the folder with the same library code as Flaccy and answers the
Subsonic REST API, so Flaccy on iPhone, Mac and Linux works with it, and so
does any Subsonic app. It runs headless: no GTK, no GStreamer.

It sends no telemetry and never contacts Midgar. It listens on this machine's Tailscale addresses
and loopback, with `lan = true` also on its local network addresses over TLS, or on the address you
configure, and reads your folder. Once for every device, it looks up what your files do not say:
covers, years and genres on MusicBrainz, the Cover Art Archive and Deezer, artist photos on Deezer
and lyrics on LRCLIB, sending only artist, album and song names. `online_lookups = false` turns
that off (see [Covers, details and lyrics](#covers-details-and-lyrics)).

Licensed GPL-3.0.

## Quickstart

The short way: install flaccy-server (below), then run

    flaccy-server setup

It asks where your music is, scans it (counting the songs as it goes), asks whether devices on this
network may connect directly (always yes without Tailscale; `--no-lan` keeps it to Tailscale),
starts the server as a service (a systemd user unit on Linux, a launchd agent on a Mac, a startup app
on Windows, where it first asks to open the firewall), and prints a QR code for the iPhone and a link
to paste into Flaccy on a Mac or Linux. `--yes` takes every
default and asks nothing; `--music PATH`, `--name NAME` and `--port N` answer the questions up
front. Run it again at any time: it keeps your setup and only prints a new code, and on a machine
where neither Tailscale nor this network would reach the server it offers to share on this network.
`flaccy-server doctor` checks Tailscale, the network, the firewall on Windows, the clock, the music
folder, the disk, ffmpeg, the databases, backups and the enrolled devices, one line each, and exits 1
when something needs fixing.

The same steps by hand:

1. Install flaccy-server (below) and put your music folder in
   `~/.config/flaccy-server/config.toml`: `music_folder = "/home/you/Music"`.
2. Run `flaccy-server serve`, or start the service unit described below. The server
   listens in plain HTTP on this machine's Tailscale addresses and on loopback, with
   `lan = true` also over TLS on its local network addresses, and closes connections
   from anywhere else before reading them.
3. Run `flaccy-server enroll --user you`. On a server with no users yet this makes
   `you` its admin. It prints a QR code, a link and a one-time code, valid for ten
   minutes.
4. In Flaccy, add a server and scan the QR code, or open the link on the device. The
   device receives a token of its own, shown once.

The first scan of a big library is built to show music early. Tags are read eight files at a
time, which matters most on an SD card, a NAS or a network share where each file costs a round
trip, and what is indexed is listed in the apps while the scan goes on, then in full when the tags
are read (a 7,400-song library on an exFAT SD card was listed in about a minute). Audio that has
no checksum of its own, which is every MP3, Opus and WAV file and any FLAC whose encoder left its
MD5 empty, is fingerprinted afterwards in the background, a minute at a time, so a new file in the
music folder is never kept waiting behind it; that is what tells a re-exported mix from a retag.
Progress is in the log (`flaccy.log` in the data folder, a line every fifteen seconds), in
`flaccy-server status` (`Scanning:`, and the songs still to fingerprint in `Last scan:`) and in
the OpenSubsonic call `getScanStatus`, whose `scanning` flag and `count` an app can poll. Its
`lastScan` moves whenever a scan adds, removes, revises or retags songs, so Flaccy apps ask it when
they come to the front (Linux every two minutes) and fetch the songs again only when it moved.

A change to the music folder is read three seconds after the last one. While a library is being
copied in, what has arrived is listed after fifteen seconds, then after thirty, and so on, a file
that is still being written last. The folder may be on a drive or a network share that is connected
after the server has started, or that goes away while it runs: the library is kept as it is, the
server looks every ten seconds and reads the folder again once there is something in it. That holds
when some other program has put a song into the empty place of the drive meanwhile. To replace a
drive with a folder at the same path that has fewer than half of its songs, give the folder another
name in `music_folder`. A network drive does not tell what other computers change on it, so the
server scans it every hour, as it does a folder the system refuses to watch. `flaccy-server scan`
scans at once, and a running server lists what it found within seconds.

The server keeps each user's playlists, loves, ratings, preferences and listens and
hands them to every device they enrolled; the wire contract is
`docs/server/PROTOCOL.md` and the calls live under `/flaccy/v1`. The OpenSubsonic API
under `/rest` keeps working for any Subsonic app, with the account described below.
What a Subsonic app stars, rates, plays, saves as a playlist or queues is the same data:
each API key writes as its own device (`opensubsonic:<key name>`), so a star in a
Subsonic app reaches the Flaccy apps of the same user and the other way round. An album
or a song names each of its genres (`genres`), and `getGenres`, `getSongsByGenre` and
`getAlbumList2` with `type=byGenre` group them the way the Genres page of the Flaccy apps
does: "hip hop" and "Hip-Hop" are one genre, and "Pop; Rock" are two. The
playlists, stars, ratings, saved queue and plays the single-user server kept before
(in `library.sqlite`) are copied to the first admin once, the first time this version
starts; the old tables stay where they were.
A Flaccy device token also works as an OpenSubsonic API key, so the app can add the library without a second key.

## Install

On Arch, from the AUR (installs `/usr/bin/flaccy-server` and the user unit):

    yay -S flaccy-server-bin

Debian, Ubuntu, Fedora and openSUSE: install the `.deb` or `.rpm` from the `server-v*`
release on https://github.com/guitaripod/flaccy/releases. It adds a system service that runs as the
`flaccy` user; edit `/etc/flaccy-server/config.toml`, then `sudo systemctl enable --now flaccy-server`.
Run the commands below as `sudo -u flaccy flaccy-server --config /etc/flaccy-server/config.toml ...`.

Any other Linux (x86_64 or aarch64, any libc): download `flaccy-server-<version>-linux-<arch>.tar.gz`
from the same release. The binary is fully static; copy it somewhere on your `PATH`.

Windows 10 and 11 (64-bit): open PowerShell from the Start menu, as yourself and not as an administrator, and run

    irm https://midgarcorp.cc/flaccy/server.ps1 | iex

It downloads the newest `flaccy-server-<version>-windows-x86_64.zip` from the same releases, checks it
against `SHA256SUMS`, puts the programs in `%LOCALAPPDATA%\Programs\Flaccy Server`, adds that folder to
your `Path`, lists Flaccy Server in the Start menu and under Installed apps in Settings, and runs
`flaccy-server setup`. Run it again to update; Settings, or `uninstall.ps1` in that folder, removes it
and leaves the music, the configuration and the data. Before running it you can set
`$env:FLACCY_SERVER_SETUP = "yes"` to take every default or `"none"` to only install, and
`$env:FLACCY_SERVER_VERSION = "1.7.0"` to choose the version.
Unpacking the zip somewhere yourself works too: a double click on `flaccy-server.exe` runs the setup the
first time, and the server in a window of its own from then on. The installer, run later, takes over from it.
The programs are not signed, so a copy downloaded with a browser asks "Windows protected your PC" first
(More info, Run anyway), and Smart App Control, where it is on, refuses them.

Docker, with the music folder mounted at `/music`:

    docker run -d -p 4545:4545 -e FLACCY_ADDRESS=0.0.0.0 -v /path/to/music:/music:ro -v flaccy-data:/data ghcr.io/guitaripod/flaccy-server

`FLACCY_ADDRESS=0.0.0.0` listens on every address, which a published port needs; without it the
image runs Easy mode and listens only on loopback and the container's Tailscale interface.

`packaging/docker/compose.yaml` adds a Tailscale sidecar. Or build from a checkout:

    cargo install --path linux/server

which puts `flaccy-server` in `~/.cargo/bin`, where the bundled user unit expects it.

Converting a song to another format, and measuring loudness, tempo and key, need `ffmpeg` on the
`PATH` of the server (on Windows `winget install Gyan.FFmpeg`, then `flaccy-server service restart` in a
new window). Playing the original file does not. Three conversions run at once; a request that
finds them all busy for 20 seconds is answered `503` with `Retry-After`.

## Configure

The configuration lives at `~/.config/flaccy-server/config.toml` (on a Mac,
`~/Library/Application Support/flaccy-server/config.toml`; on Windows,
`%APPDATA%\flaccy-server\config.toml`, where a path goes between single quotes, as in
`music_folder = 'D:\Music'`, because a double-quoted one needs every backslash twice):

    music_folder = "/home/you/Music"
    address = "127.0.0.1"
    port = 4545
    data_dir = "/home/you/.local/share/flaccy-server"
    behind_proxy = false
    mode = "easy"
    hosts = ["music.example.org"]
    lan = true
    lan_name = "music-box"
    backup_dir = "/mnt/nas/flaccy"
    online_lookups = true
    music_videos = false

Only `music_folder` is required. `address` defaults to `127.0.0.1`, `port` to
`4545` and `data_dir` to `~/.local/share/flaccy-server` (on a Mac,
`~/Library/Application Support/flaccy-server`; on Windows, `%LOCALAPPDATA%\flaccy-server`), which holds the library
database (`library.sqlite`), the users, devices and audit trail (`security.sqlite`),
the sync state (`state.sqlite`), the credentials file, the cover cache and
`flaccy.log`. It also holds the server's keys, so on Windows choose a folder that no other account may
open: a file there is as private as its folder.

`mode` is `"easy"`, the default and the only mode in this release; `"household"` is
refused when the file loads. In easy mode `address` is superseded by the tailnet
binding: leave it at `127.0.0.1` and the server listens on loopback and every
Tailscale address of the machine, following the interfaces as they change. Set
`address` to anything else and the server listens only there (for example `0.0.0.0` in
a container), without the tailnet binding.

`music_videos` (default `false`) has the server find each song's music video on YouTube, line it up
with your file and keep it, without its sound, for a device that shows one behind its player. No
Flaccy app in a store asks for them. It needs `yt-dlp` and `ffmpeg` on the `PATH` of the server;
without them the log says which is missing. The videos lie in `videos` in the data folder, at most
10 GB and none that nobody played for a month. When Flaccy for Linux runs on the same computer, the
videos it already chose, and the ones you chose by hand there, come first.

`lan` (default `false`; `setup` writes `true` unless told `--no-lan`) also shares on the local
network: devices on the same Wi-Fi connect without Tailscale. The server binds the private
addresses of the machine's real interfaces (not container, virtual machine or VPN ones), admits
peers from private and link-local ranges, and speaks TLS to them with a self-signed certificate
around a key it makes once (`lan-key.der` in the data folder, mode 0600). Devices pin that key when
they are added, so keep the file with the data folder when you move the server, or every device has
to be added again. Tailscale and loopback connections stay plain HTTP on the same port. Enrollment
links name this network's address by Bonjour name when the machine has one (macOS always; Linux
while avahi runs, using the name avahi actually publishes; Windows when it answers for its own name,
which the server asks it first), with the IP as the fallback; set
`lan_name` (without `.local`) to choose the name. `flaccy-server doctor` prints the address devices
are given.

`hosts` (default none) lists names clients may put in the server URL besides the ones the server
always answers to: any IP address, a name without a dot (`arch`), `localhost`, this machine's own
names, and names ending in `.ts.net`, `.local`, `.lan`, `.home.arpa` or `.internal`. An entry is
an exact name or `*.example.com` for everything under a domain. The server answers
`403 browser_refused`, on `/rest` as well, to any other dotted name in `Host` (which is how a
DNS-rebinding page reaches a server), to a request that carries an `Origin` header, and to one a
page on another site made (`Sec-Fetch-Site: cross-site`). It never enables CORS, so a web page
cannot use it; use an app. Behind a proxy on your own domain, add the name the proxy forwards.

`behind_proxy` (default `false`) tells the server that a reverse proxy on this
machine, such as `tailscale serve`, is the only thing connecting to it. Failed
logins are then counted against the first address in `X-Forwarded-For` rather
than the proxy's address. Leave it `false` when clients connect directly: any
client can send any `X-Forwarded-For` value, so turning it on for a directly
reachable server lets a guesser dodge the lockout.

## Devices, users and the audit trail

    flaccy-server enroll --user NAME [--url URL] [--ttl 10m] [--json]
    flaccy-server user add NAME [--role member]
    flaccy-server user list
    flaccy-server user role NAME ROLE
    flaccy-server device list [--user NAME]
    flaccy-server device waiting
    flaccy-server device allow CODE [--user NAME]
    flaccy-server device deny CODE
    flaccy-server device revoke ID
    flaccy-server audit verify
    flaccy-server status [--json]

`enroll` makes a code that works once and prints it with a `flaccy://server?...` link
and a QR code. `--url` is how the device reaches the server (default
`http://<this machine's name>:<port>`) and `--ttl` how long the code lasts (seconds,
or a number with `s`, `m` or `h`, at most 24 hours). With `--json` it prints
`{link, code, url, user, expiresAt}` and nothing else. A user must exist before
being enrolled, except on a server with no users, where the first enrollment creates
an admin.

An Apple TV asks to join instead: it finds the server on the local network, or is given its
Tailscale address, and shows four digits. Flaccy on any device you already use asks whether
to let it in, and so does this machine: `device waiting` lists who asks, `device allow 4821`
lets that one in as a device of the admin or of `--user`, and `device deny 4821` turns it
away. A question lasts ten minutes. The digits only tell you which screen is asking; they
open nothing by themselves. To be found, the server announces its name and its local network
address over Bonjour while `lan = true`, with a responder of its own that needs no avahi.

Roles are `admin`, `member`, `guest` and `pending`. Members keep their own playlists,
loves, ratings and listens and can edit household playlists; guests read what is
shared with the household and store nothing; a pending user's devices may do nothing
until an admin gives the user a role. `device revoke` takes effect on the device's
next request. `audit verify` walks the hash chain that records every user, device and
role change and names the first entry that was edited or removed. `status` adds the
users, devices, change head, listen count and database sizes to its report, and
`--json` prints it as one JSON document.

A device token that matches nothing counts against the sender's address: ten in ten
minutes lock that address for ten minutes (`429`, `Retry-After`). Five wrong
enrollment codes in a minute from one address pause enrolling for that address for a minute,
and sixty from all addresses together pause it for everyone; one address's lock never blocks
another.

## Backups and restore

    flaccy-server backup [--to DIR]
    flaccy-server restore FILE
    flaccy-server export --user NAME --format json|m3u8|jsonl --out DIR

While `serve` runs it backs up at about 03:30 local time (plus or minus ten minutes)
into `backup_dir`, `<data_dir>/backups` unless you set it; point it at another disk
or a mounted share with `backup_dir = "/mnt/nas/flaccy"`, or turn the nightly backup
off with `backup_dir = ""`. A server that was off at 03:30 backs up five minutes
after it next starts. Each backup is `state-YYYYMMDD-HHMMSS.sqlite` (playlists,
loves, ratings, history) and `security-YYYYMMDD-HHMMSS.sqlite` (users, devices,
token hashes), made with SQLite's online backup, checked with
`PRAGMA integrity_check` and mode 0600. Keep the `security-` files as private as the
data folder; the `state-` files hold no secrets. Last.fm connections are not backed up;
reconnect with `flaccy-server lastfm connect`. The last 14 days and 8 weeks are
kept and older files are deleted only after a newer backup verified. `library.sqlite`
is not backed up: a scan rebuilds it. `backup` makes one now, while the server runs,
and `status` shows the last result under "Last backup". A failing nightly backup
logs a warning once a day and never stops the server.

`restore FILE` takes a `state-*.sqlite` and needs the server stopped: it refuses
while `serve` holds `server.lock` in the data folder. It checks the file, keeps
the current one as `state.before-restore-<time>.sqlite`, swaps the backup in, and
changes the server's incarnation. Users, devices, tokens and revocations stay as
they are. If `security.sqlite` is lost as well, copy a `security-*.sqlite` to the data
folder as `security.sqlite` first and restore after, so the new incarnation is the one
that stays. Devices see the new incarnation, then send again whatever the backup lacks.

`export` writes one user's data: `json` is one document of playlists, loves,
ratings, preferences and player sessions; `m3u8` is one playlist file per playlist
with paths relative to the output folder; `jsonl` is the listens in the shape
ListenBrainz imports. Exports never contain tokens or Last.fm keys.

## Set up the OpenSubsonic account and a client

Choose the account password (at least 8 characters):

    flaccy-server password set

Make an API key for each device. The key is shown once; store it now.

    flaccy-server key add "iPhone" --url https://<machine>.<tailnet>.ts.net

With `--url` the command prints a QR code. In Flaccy, add a server and scan
it. Other commands: `flaccy-server key list`, `flaccy-server key revoke <name>`
(the device is refused from its next request), `flaccy-server scan` (index the
folder once and exit; a running server follows) and `flaccy-server status`.

## HTTPS with Tailscale

Flaccy can use plain http on a network you trust, but over the internet use
HTTPS. With Tailscale, let `tailscale serve` terminate TLS and forward to the
server on the same machine:

    tailscale serve --bg http://127.0.0.1:4545

Then set `behind_proxy = true` in `config.toml`, so lockouts count clients,
not the proxy, and list the proxy's public name under `hosts`
(`hosts = ["<machine>.<tailnet>.ts.net"]`), because the proxy forwards it as the `Host`.
Restart the server.

## Run it as a service

`flaccy-server setup` installs it for you. By hand on Linux:

    mkdir -p ~/.config/systemd/user
    cp apps/flaccy/linux/server/flaccy-server.service ~/.config/systemd/user/
    systemctl --user enable --now flaccy-server

`flaccy-server service start`, `stop`, `restart` and `remove` drive what `setup` installed, on every system.
A start or restart says so only once the server answers, and a mistake in the configuration is told before
the running server is stopped. `remove` keeps the music, the configuration and the data, and `setup` brings
the server back.

The unit restarts the server after a failure and runs `flaccy-server serve`
from `~/.cargo/bin`. Edit `ExecStart` if the binary lives elsewhere. It sets `LimitNOFILE=65536`;
without it the server logs a warning at start when the open-files limit is below what 512
connections need.

The server holds at most 512 connections, 64 per source address; the next one is closed unread
(logged once a minute), and when the server is full a device with few connections takes the place
of an idle connection of the address holding the most. A connection must deliver a request head
within 10 seconds of opening or of its first byte, and may idle 75 seconds between requests, so
stalled sockets cannot keep devices out.

By default a user service stops when you log out. `setup` offers to keep it running; by hand:

    loginctl enable-linger $USER

On a Mac `setup` writes `~/Library/LaunchAgents/cc.midgarcorp.flaccy-server.plist` and starts it
with `launchctl`. The first time another device connects, macOS asks whether `flaccy-server` may accept
incoming network connections: choose Allow, because until then other devices time out while this Mac
still reaches the server on loopback.

On Windows `setup` lists the server among the apps that start when you sign in (Settings, Apps, Startup),
since a service would need an administrator. `flaccy-serverw.exe` runs it without a window and starts it
again when it fails; it ends when you sign out. Windows Firewall lets other devices in only after an
administrator allows it, which `setup` asks for before the server first listens. The rule admits this
network and your tailnet. Closing that question, or Windows' own, leaves the devices out:
`flaccy-server doctor` says so, and `flaccy-server setup` asks again.

A Mac and a Windows PC stay awake while a device plays from them: every song sent asks for as long as it
lasts and five minutes more, and the screen may still switch off. A computer that sleeps cannot be
reached. On Linux nothing holds the machine awake; a server that sleeps by itself needs its own setting.

While running, the server tidies itself once a day: it drops the stored results of mutations
older than 30 days (and beyond the newest 1,000 per device), empties the write-ahead logs and
refreshes the query statistics. A stop request (SIGTERM or Ctrl-C) closes the live sockets, lets
requests in flight finish and closes the databases. A folder a system keeps for itself is never
read: the recycle bins and snapshots of Windows, Synology, QNAP and other NAS systems, and `lost+found`.

## The live channel

`GET /flaccy/v1/live` is a WebSocket that tells a device when another device changed something
(a poke, after which it pulls) and relays what is playing and play, pause or skip commands between
one user's devices. See `docs/server/PROTOCOL.md` section 9. It needs a device token.

## Sound Check

The server measures every song's loudness once (ITU-R BS.1770, the meter the Flaccy apps use),
in the background at the lowest priority, and answers it on every song as OpenSubsonic
`replayGain` (`trackGain` against −18 LUFS, `trackPeak`). Flaccy plays a streamed song at the
right level from its first second, and any player that reads `replayGain` gets the same. A pass that measured
songs moves `lastScan` in `getScanStatus`, so clients fetch the new levels. A song is
measured again only when its file changes; measurements live in `library.sqlite`. Without ffmpeg
songs carry no `replayGain`, and the log says so once.

## Tempo, key and energy

The same pass hears how fast each song is, its key and how much energy it has. This is measured from the
sound on your own computer: no AI model is asked, nothing is sent anywhere, and the same song always gets
the same answer. Every song carries

- `bpm`, the beats a minute, where any OpenSubsonic player looks for it;
- `flaccyKey`, such as `F#m` or `Bb`;
- `flaccyEnergy`, from 1 for a lullaby to 10 for the wildest.

A tempo or a key the file's own tags state comes first, so correct a wrong one there. Where the beat or the
key is in doubt, as in orchestral music and much of rap, the song carries none rather than a guess. Against
the tempos Deezer publishes for 392 songs of mine, nine in ten had one, and nine in ten of those agreed,
counting half and double time as the same. Keys are harder: about half of my songs have none, and of 46 famous
songs that got one, about two in three were exactly right and most others were a neighbour, such as A minor
for C major.

### Into the files

Other players read the files and not my server, so one command writes what it knows into them:

    flaccy-server tag preview
    flaccy-server tag write
    flaccy-server tag undo

`write` adds `BPM`, `INITIALKEY`, `ENERGYLEVEL`, `REPLAYGAIN_TRACK_GAIN` and `REPLAYGAIN_TRACK_PEAK`, and the
album's year and genre, to every FLAC and MP3 that lacks them (`TBPM` and `TKEY` in an MP3). A tag that is
there is never changed, the sound stays the same to the last bit, which is checked after every file, and
the file keeps its date. Each added tag is noted in `library.sqlite`, and `undo` takes out those that still
say the same. The server never does this by itself.

**If a torrent client shares some of these files, list them first.** It can no longer share a file whose
tags have changed. Put their paths in a text file, a song or a folder on each line, and pass it on:

    flaccy-server tag write --skip-list ~/shared-songs.txt

Files with hard links are left alone for the same reason. So are Opus, Ogg, M4A and the rest: Flaccy tells
those recordings apart by the whole file, and a new tag would make a song look like another mix of itself.

## Versions of a song

A re-export saved over an existing file keeps its song id, so playlists and
play counts survive it. The server gives each new mix of a song a higher
`flaccyRevision`; a client that sees the number go up knows a new mix arrived
and can fetch it. Playlist entries carry the same number.

## Covers, details and lyrics

An album whose files carry no picture takes the one lying beside its songs: `cover.jpg`,
`folder.jpg`, `front.png` or any JPEG, PNG or WebP with cover or front in its name, up to 25 MB.
A set in `CD1` and `CD2` folders may keep it in the folder around them. A picture in a folder
where most songs belong to different albums is left alone. New pictures are found at the next scan.

An album shows the year and the genres its songs' own tags name, the ones at least half of its songs
agree on. The original release date comes before the date of the edition you have, and genres may be
separate fields, a list with semicolons or the numbers old MP3 taggers wrote. What you set for an
album in a Flaccy app comes before its tags.

The server looks up, once for every device, what the music files and folders do not say, and keeps
it in the library database:

- a cover, year and genre for every album whose files lack them (MusicBrainz, then the Cover Art
  Archive, then Deezer for the cover), newest albums first;
- a photo of every artist (Deezer);
- the lyrics of every song (LRCLIB), unless a `.lrc` or `.elrc` file beside the song or a lyrics
  tag already has them.

Devices get all of it through the calls they already make (`getCoverArt`, `getAlbum`,
`getArtistInfo2`, `getLyricsBySongId`) and `GET /flaccy/v1/library/lyrics`, and Flaccy apps
linked to the server stop asking those sources themselves for its songs. A scan that adds music
starts the lookups again; a source that fails or asks the server to slow down rests that lane
for five minutes, longer each time, up to four hours. A song or album nobody knows is asked
about again after a month. `flaccy-server status` shows how far it has got:

    Lookups:      covers for 598 of 612 albums, photos of 250 of 300 artists, lyrics for 6,100 of 7,412 songs; 426 still to look up

Only names travel: the artist, album and song title, and the song's length for lyrics. Set
`online_lookups = false` in `config.toml` to turn this off; lyrics and covers kept
beside the songs or inside the files are still served.

## Last.fm

Two optional features, both off until `lastfm_api_key = "..."` is in `config.toml`
(or `FLACCY_LASTFM_KEY` is in the server's environment).

History: set the account whose history the server brings in, and Flaccy apps
that see the `lastfm.history` feature stop syncing it themselves.

    flaccy-server lastfm account --user marcus marcus_fm

The server reads the public history one page a second, resumes after a restart
and checks for late scrobbles once a day.

Scrobbling for other apps: plays that third-party OpenSubsonic clients report can
be sent to your Last.fm account by the server. Flaccy apps scrobble for themselves
and are never sent twice.

    flaccy-server lastfm connect --user marcus
    flaccy-server lastfm status
    flaccy-server lastfm disconnect --user marcus

If Last.fm stops accepting the connection the relay pauses, `lastfm status`
says why, and `lastfm connect` again resumes it.

## Troubleshooting

The server answers Subsonic error codes. Find the code your client shows:

- **0**: something failed that has no code of its own. For a conversion
  message that names ffmpeg, install it (`pacman -S ffmpeg`,
  `apt install ffmpeg` or `winget install Gyan.FFmpeg`), make sure it is on the server's `PATH`, or ask the
  client for the original file (`format=raw`).
- **10**: the request left out a parameter. Usually the client is missing its
  user name, password, token or API key; check what the client has saved.
- **40**: the user name, password or token is wrong, or the server has no
  account yet (run `flaccy-server password set`). After ten failed logins
  of the same kind (passwords, or unknown API keys) within ten minutes the message reads "Too many failed logins from <address>."
  A good login with a different key does not clear it. Wait ten minutes, then check the credentials. If every client hits this
  at once behind a proxy, set `behind_proxy = true`.
- **41**: flaccy-server never sends this code. If you see it, the address you
  are using is not this server.
- **43**: the request carries both an API key and a user name. Send the key
  alone.
- **44**: the API key is unknown or was revoked. Make a new one with
  `flaccy-server key add <name>` and pair the device again.
- **50**: the user may not do that: a guest changes nothing, and only a
  household playlist's owner can delete it or change who sees it. Ask the admin
  for the `member` role.
- **70**: the song, album or playlist no longer exists, usually because the
  folder was rescanned. Refresh the client's library and pick it again.

Cover pictures are limited to 16 megapixels and 8192 pixels on a side (`413 too_large`), 500 MB per
user in all; `getCoverArt` sizes round up to 64, 128, 256, 512 or 1024 pixels, and images no
playlist uses as a cover are deleted a week after their upload by the daily tidy.

The log is `flaccy.log` in the data folder. A lockout is written there when it
starts, with the address it applies to.
