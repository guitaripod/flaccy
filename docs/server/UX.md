# Flaccy Server: the first ten minutes

The experience contract for every client (iPhone, Mac, Linux) and the server's own terminal. Copy is final English; keys are added to `Localizable.xcstrings` and translated into the ten catalog locales. Rules from the repo apply: an error or empty state names what failed, the cause when known, and the next step; haptics on every interaction; no modal paywall; prices from `StoreProduct.price`.

## 1. Goals

- From "I have a computer with my music on my Wi-Fi" to a synced phone in under five minutes on a Mac and ten on Linux, with no config file, no terminal on the Mac and no other app to install. Tailscale is the optional way to listen away from home, never a prerequisite.
- The person never types a URL if they can scan a code, never types a code if they can tap a link, never sees a protocol word.
- Every failure says what to do next, in the order a person would try it (same Wi-Fi or Tailscale on? code fresh? server up?), and never shows a command or a protocol word in the apps.
- After setup nothing needs attention. There is no sync button.

## 2. The server's terminal

`flaccy-server setup` is a conversation, not a form. Defaults are in brackets and Return accepts them, which the first setup says before it asks.

```
Flaccy Server 1.0

Press Enter for the answer in brackets, or type your own.
Where is your music? [~/Music]
  Found 7,412 songs in 612 albums.

  1,200 songs so far…
Also share with devices on this network that don't use Tailscale? [Y/n]

Tailscale: connected as arch (100.91.211.44).
This network: devices on the same Wi-Fi connect to arch-2.local.
Your name on this server? [marcus]
Starting the server on port 4545... ready.
Keeping it running after you log out... done (flaccy-server.service).

Scan this with the camera in Flaccy on your iPhone:

  <QR code>

On a Mac or Linux, paste this link into Flaccy's Add Flaccy Server window:
  flaccy://server?url=http%3A%2F%2Farch%3A4545&enroll=…&name=arch&pin=…&alt=https%3A%2F%2Farch-2.local%3A4545&alt=https%3A%2F%2F192.168.1.197%3A4545

The code works once and expires in 10 minutes. Make another with `flaccy-server enroll`.
```

- No Tailscale: no question about this network (it is the only way in), and `Tailscale: not installed. Devices on this network connect directly; add Tailscale (tailscale.com/download) to listen away from home.` (`installed but not connected (<reason>)` when it is there but signed out). Only `--no-lan` without Tailscale stops with `Tailscale isn't running on this machine. Flaccy Server reaches your devices through it. Install it from tailscale.com/download, sign in, then run this again.`
- An existing setup with neither Tailscale nor this network asks `Tailscale isn't running here. Share with devices on this network instead? [Y/n]` and adds `lan = true`.
- Port taken: ``Port 4545 is in use by <process>. Run `flaccy-server setup --port 4546`, or stop that program and run this again.`` When a later setup finds another Flaccy Server on its port (another account's on the same computer, or an app's), it says so and shows no code, which would let devices into the wrong one; `doctor` tells the two apart as well.
- Folder empty: `That folder has no music yet. Flaccy Server will pick files up as you add them.`
- `flaccy-server doctor` prints one line per check (`✓` or `✗` plus the fix), in the order Tailscale, bind, this network (what devices on it are given, or that they cannot find the server and the line that lets them), firewall (Windows), clock, music folder, disk, ffmpeg, database, last backup, clients.
- `flaccy-server service start|stop|restart|remove` drives what setup installed, with the same words on every system, and setup, `doctor` and `restore` name these commands. A start or restart reports success once the server answers; a configuration that cannot be read is told before a running server is stopped.
- Windows: one line in PowerShell installs it, `irm https://midgarcorp.cc/flaccy/server.ps1 | iex`, and goes straight into setup. Before the server first listens setup asks `Windows Firewall keeps your other devices out. Let them reach Flaccy Server? Windows asks you to allow it. [Y/n]`, because Windows' own question, closed or answered by someone who is not an administrator, blocks the program for good. A refusal prints the two commands an administrator can run. Nothing opens a window: the server starts with the person's sign-in and shows in Task Manager and Settings as Flaccy Server. **Flaccy Server** in the Start menu runs setup again, which keeps everything and shows a code for another device; its window waits for Enter, and so does the one a double click on the unpacked program opens.
- On a Mac and on Windows setup says that the computer stays awake while a device plays from it, and that one that sleeps cannot be reached.

## 3. Adding a server in the app

One sheet, **Add Flaccy Server**, reached from Settings → Servers → Add, from the `flaccy://server` link, from the getting-started guide and from the welcome (section 7). A scanned code connects at once, because pointing the camera is the person's tap; a link opened from elsewhere only fills the fields, and Connect is one tap.

Opened on its own (not pushed from the setup guide) and until it connects, the sheet opens with an intro in place of a navigation title: the server mark, **Connect Your Flaccy Server**, "On the computer with your music, run `flaccy-server enroll`, or choose Add a Device in Flaccy on a Mac. Then scan the code it shows." with the command in monospace and never broken across lines, and a **New to Flaccy Server? Set It Up** link that pushes the setup guide; connecting from the guide closes the sheet. The Mac sheet carries the same steps as three numbered lines, and the Linux dialog as its lead.

| Step | What the person sees |
|---|---|
| Scan or paste | A camera view on iPhone ("Point at the code on your computer"), a paste field and a link drop target on Mac, a text field on Linux. Below it, "Type it instead" shows two fields: **Address** (`arch` or `100.91.211.44`) and **Code** |
| Checking | "Connecting to arch…" with a spinner, five second timeout per attempt |
| Connected | A success haptic and "Connected to arch." Under it: "Your playlists, loves and history now sync with this server. Its music is in your library under Servers." Button: **Done** |

- A link with `enroll` is a Flaccy Server; a link with `key` is an OpenSubsonic server and keeps today's sheet. Typed addresses are probed with `GET /flaccy/v1/hello` first; if it answers, the code field appears, otherwise the old flow runs.
- The code field groups as the person types (`ABCD-EFGH-…`), ignores spaces and dashes, accepts lower case, and reads `O` as `0` and `I`/`L` as `1`.
- The address field accepts `arch`, `arch.tailnet-name.ts.net`, an IP, with or without `http://` and a port (default 4545).

### Errors

| Situation | Title | Body | Buttons |
|---|---|---|---|
| Unreachable, timeout | Can't reach arch | Check that arch is on and on the same Wi-Fi as this device, or that Tailscale is on for both. Then try again. | Try again, Open Tailscale (iPhone, Mac) |
| Unreachable or not found while Local Network is off for Flaccy (iPhone, iPad, Mac) | Local Network is off for Flaccy | Flaccy needs it to reach arch over your Wi-Fi. Turn it on in Settings, then try again. | Open Settings, Try again |
| Name not found | Can't find arch | Check the address shown on arch, or scan its code again. | Try again |
| Code refused | That code didn't work | A code works once and lasts 10 minutes. Make a new one on arch and try again. | Try again |
| Key changed | arch has a new security key | It doesn't match the key from when this device was added, so nothing was sent. If arch was reinstalled or moved, remove it and add it again with a new code. | OK |
| Too many wrong codes | Too many tries | Wait a minute, then try again. | OK |
| Not a Flaccy Server | arch isn't a Flaccy Server | It answered, but not as Flaccy Server. If it is Navidrome or another Subsonic server, add it as a regular server. | Add as regular server, Cancel |
| Server too old | Update your Flaccy Server | This version of Flaccy needs Flaccy Server 1.0 or newer. Update Flaccy on the Mac that shares, or the flaccy-server package on the computer that runs it. | OK |
| App too old | Update Flaccy | arch needs a newer Flaccy than this one. | Open App Store (iPhone, Mac) |
| Server clock wrong | The clock on arch is wrong | Sync stays off until the date and time on arch are right. | OK |

## 4. Living with it

Settings → Servers lists the server like any other, with a **Sync** badge. Its row shows one status line:

| State | Line |
|---|---|
| Idle, up to date | Synced just now / Synced 4 minutes ago |
| Working | Syncing 12 changes… |
| Offline | Offline. 4 changes will send when arch is reachable. |
| Unreachable | Can't reach arch. Same Wi-Fi, or Tailscale on? |
| Key changed | arch has a new security key. Remove it and add it again to keep syncing. |
| Not Pro | Sync is a Flaccy Pro feature. Songs still stream. |
| Needs the person | Update Flaccy to keep syncing. / Update your Flaccy Server to keep syncing. |
| Disk full on the server | arch is out of disk space. Free some up and Flaccy retries by itself. |
| Server clock wrong | The clock on arch is wrong. Sync is paused. |
| Device removed on the server | arch no longer accepts this device. Disconnect it, then add the server again. |

Tapping the row opens **arch**:

- A hero on a gradient seeded by the server's name, reaching under the navigation bar and stretching when pulled: the server mark, the name and address, a card with the status line (and "Last synced…" only when the status line does not already say when), then **Songs | Covers | Lyrics** counts and one line on what the server looks up. The bar shows the name only once the hero's name has scrolled under it. Lines: "arch looked these up once for all your devices." when done, "arch is finding covers, artist photos and lyrics for 1,312 more…" while working, "arch doesn't look up covers or lyrics. Set online_lookups = true in its config.toml to have it find them for all your devices." when off, and "Update arch to have it find covers and lyrics once for all your devices." for a server older than 1.5.0, whose counts show a dash. The counts re-poll every 15 seconds while the server is working, and pull to refresh reloads them. Mac shows a **Looked Up for You** section with Covers and Lyrics rows and the line; Linux a **Looked up for you** group with album covers, artist photos and lyrics as "found of total".
- *Library*: "Show arch's music in my library" (on).
- *Sync* (Pro): a switch "Sync with arch" (on); when the person is not Pro the row reads "Sync playlists, loves and history · Pro" and opens the paywall, never anything automatic.
- *Devices*: this iPhone (renamable), the others with "last seen"; swipe to remove another device. Removing asks first: "Remove Pixel?" and "Pixel stops syncing with arch. Its playlists and history stay on it, and arch keeps its copy." with **Remove** and **Cancel**. A device the server no longer accepts shows "arch no longer accepts this device" in place of the list, and its song count line in *Library* says the same.
- *Disconnect this device*: confirmation "This iPhone stops syncing with arch. Your playlists and history stay here, and arch keeps its copy." The server and the data on it are never touched by Disconnect.

First connect with data on both sides shows one informational summary sheet, only when something merged: "We combined your playlists. Road Trip and Workout were on both devices and are now one each. N songs are now loved here, from your other devices." with a single **OK**. There is no Undo: a love is shared state, so unloving it here would unlove it on every device. A playlist is combined when both devices had one with the same name before connecting (see PROTOCOL.md section 13); a love counts when another device loved a song this one has. The engine reports it (`ServerSyncEngine.firstConnectMerge()` on Apple, once the first sync has settled and the server's songs have reached the library); a first sync that combined nothing shows no sheet.

## 5. Mac and Linux

- Mac: Settings → Servers pane with **Add Flaccy Server…**, **Paste Link**, link drops, and the same sheet text. A menu bar status line when the menu bar extra is on.
- Mac, sharing: **Share this Mac's library** has one more switch under it, **Devices on this Wi-Fi connect directly** (on by default). The status line reads "Sharing 7,412 songs on Marcus's Mac", with ". Add Tailscale to listen away from home." while Tailscale is off; "Tailscale is off and this Wi-Fi isn't shared, so only this Mac can play it. Turn on either one." or "This Mac isn't on a network, so only it can play the library. Join Wi-Fi or turn on Tailscale." when no device could connect. **Add a Device…** works as soon as either way in exists; its sheet shows the QR code for the iPhone or iPad, the link to paste on another Mac or Linux, and where devices connect ("On this Wi-Fi: Marcuss-Mac.local", "With Tailscale: 100.91.211.44"). The Debut's **Listen on Your iPhone…** asks with the same introduction Settings uses before it starts sharing.
- Linux: Preferences → Servers → **Add Flaccy Server**, one dialog with the same steps and copy; the status line under the server name; `FLACCY_DEMO_SERVER=1` for screenshots against a throwaway server.
- Every control has a VoiceOver / Orca label, scales with Dynamic Type / interface scale, and reports the status line as a live region.

## 6. Quiet nudges

- Settings → Servers has a footer for people with no server: "Music on another computer? Flaccy Server plays it here and keeps playlists, loves and history in sync. Free: midgarcorp.cc/flaccy/server".
- The iPhone's empty library has **Stream from a computer or server**, which asks "Where does it play from?": **Flaccy Server on My Computer** (Connect Your Computer) or **Navidrome or Another Subsonic Server** (Add Server).
- The getting-started guide gains one card, "Hear your whole library on every device", linking to the same sheet.
- Nothing appears on Home, and nothing nags: a person who closes the footer or the card never sees it again.

## 7. First launch

A new Flaccy with no music and no server opens on a welcome (`Features/Welcome`) that asks one question, **Where is your music?**, with three answers and a way out:

| Answer | Where it goes |
|---|---|
| **On my computer** (first, highlighted) | **Send Music over Wi-Fi** (Wi-Fi Transfer from the computer's browser), whose footer "Rather stream your whole library without copying it?" opens **Connect Your Computer**: two numbered steps. 1 Start Flaccy Server: on a Mac, Settings › Servers › Share this Mac's library; on Linux or a NAS, install and run `flaccy-server setup`; a button sends the setup guide (midgarcorp.cc/flaccy/server) to the computer by AirDrop, Messages or Mail. 2 **Scan the Code** ("Keep this iPhone on the same Wi-Fi"), which opens the camera inside Add Flaccy Server; scanning connects at once, and Done closes the welcome on a library that already shows the server's music. "Type the Address Instead" opens the same screen without the camera. Then, unnumbered, **Away from home?** with **Get Tailscale**. Showing the guide asks iOS for local network access, so the permission alert is answered before the first scan |
| **On this iPhone or in Files** | Closes the welcome and opens the Files picker |
| **On a music server** | Closes the welcome and opens Add Server (Navidrome, Jellyfin with its Subfin plugin, Subsonic) |
| *Just looking? Play the free sample album* | Closes the welcome and downloads the sample |
| **Not Now** | Closes the welcome; Home's get-started card stays |

It shows once, never to a person who already has music or a server, and never in a test, exercise or screenshot run (`--show-welcome [server]` forces it). On the Mac, the first-launch panel has "Music on another computer? Connect to Flaccy Server…" and **Not Now** (it does not come back; Home's first-run card keeps the same ways in), the folder picker opens on the Music folder and says where the Music app keeps its media, a chosen folder with no music says so and offers **Choose Another Folder…**, and once the library is there, the card Home shows on its first day offers **Listen on Your iPhone…**, which turns on Share this Mac's library and shows the code to scan. Linux opens on the same question in its empty library: **Choose Music Folder…** (the folder chooser itself, naming the folder Flaccy reads now), **Connect to Flaccy Server…**, **Add a Music Server…**, **Play the Free Sample Album**, and "Or drop music files onto this window."; a scan that cannot read the folder says why instead of "Library up to date". The free sample album never counts as the library: music the person adds after it still gets its Debut.

## 8. Moving to the server

A person whose music already sits on the iPhone, iPad or Mac, and whose server holds the same songs, can play them from the server instead and free the room, keeping every playlist place, love, play count, song volume, lyrics timing and custom cover. It works with any server added to the library (Flaccy Server or Subsonic), and with or without Pro: nothing is synced by it.

- **When it is offered.** Once, right after a server's songs first reach the library, and only when the server holds songs that are on this device; the merge summary of the same connection shows first, and the offer follows when it is closed. Afterwards the server's screen has an **On This iPhone** (iPad, Mac) section with **Songs Also on arch** and its count and size; Subsonic servers have **Play Songs from arch…** in their menu (iPhone) or **Play Here…** (Mac). It never comes back by itself.
- **The sheet.** "Play from arch", "6,797 songs on this iPhone are also on arch.", "They can play from arch instead and keep their playlists, loves, plays and song volumes." Two choices: **Free Up 54 GB** (songs stream; download any of them again to play offline) with **Keep Loved Songs Downloaded** (on, with its count and size), or **Keep Them Downloaded** (the files stay as the server songs' downloads; nothing downloads again). Under them, "1,547 songs aren't on arch, so they stay here." On the Mac, "Files this Mac no longer keeps go to the Trash." Buttons: **Play 6,797 Songs from arch** and **Not Now**.
- **Moving.** "Switching to arch…" with a bar and "3,200 of 6,797 songs"; the sheet can close, and a toast says when it is done. The result: "6,797 songs now play from arch.", "Freed 54 GB.", "54 stay downloaded for listening offline.", the songs that stay, and **Done**. A file that could not be kept downloaded says so and streams.
- **Failures.** Freeing room asks the server first; one that cannot be reached shows "The songs didn't move" with the server's own failure line (same Wi-Fi, Tailscale on) and **Try Again**. A Mac that shares its library cannot move: "This Mac shares its library with your other devices, so its music stays here."
- **What counts as the same song.** The same song key (lead artist and title), and then the same audio, or the same album within two seconds, or the same track number within a second on an album spelled differently (a "Disc 2" suffix; a live take runs differently and stays). Further copies of a song on the device fold into it. A song with an earlier mix kept beside it stays. Everything else stays and is named as staying.
- **After a move, the library is one list.** Clean Library (on by default; Settings → Library → Organize, the Mac's Library pane, Linux Preferences) shows each song once wherever its copies live: on this device, on a server, or on the same album under another artist credit (a compilation's "Various Artists" copy and the performer's copy), and an album page lists each of its songs once. Touch and hold a song for **Copies of This Song**: each copy with its place (On This iPhone, or the server's name), Downloaded, quality and length; a copy on this device can be deleted there, and a server's copy only loses its download. The **Offline** chip, offered once a server is added, keeps what plays with no server in reach (files here, and server songs kept whole), and a source chip narrows each album to that source's songs.

## 9. Play On

Play On is how a person moves music between their devices and works one from another, through their own Flaccy Server (contract: PROTOCOL.md section 9.1). It is part of Flaccy Pro on iPhone, iPad and Mac, together with sync, and free on Linux; the trial includes it.

- **Where it lives.** iPhone and iPad: the AirPlay capsule under the player becomes **Play On** (the person's devices first, then **AirPlay & Bluetooth**), so the row keeps its width on the smallest phone. Mac: a Play On button in the transport bar beside the volume, opening a popover. Linux: the same button in the transport, hidden while no Flaccy Server is connected, opening a popover.
- **The list.** Two things a person wants are two halves that are never the same press: sending the music in hand away, and working music that is already somewhere else. At the top stands the music in hand, its cover, song and artist with the device it plays on ("Playing on Kitchen", or this device by its name alone, "This iPhone · Paused"), and the other device's volume while one is controlled. Under it:
  - **Send Music To**, with every other device that is online, and this one (**This iPhone**, **This Mac**, **This Computer**) first while another is controlled. Each place carries its kind's icon and what it plays now. iPhone and iPad show them as tiles with **AirPlay & Bluetooth** as the last, the Mac, the Apple TV and Linux as rows. Under the places, while another device is controlled: **Stop Controlling**, which comes back to this device and leaves the music where it is.
  - **On Your Other Devices**, a card for each device with music of its own: cover, song, device, and two buttons, **Control** and **Play Here**. The line under the heading says the difference: "Control leaves the music where it is. Play Here moves it to this device."
- **Sending.** A press on a place moves the music there with its queue, place, shuffle and repeat, whatever that device was playing. On iPhone and iPad the cover can also be picked up and carried onto a tile, or thrown at one ("Tap a device, or throw the cover at it."): the tiles light up, a tick says the cover is over one, a throw flies on to the tile it was aimed at, and a cover let go of anywhere else goes back. The place shows that the music is coming and then a check, the message says "Now playing on Kitchen.", this device pauses, and the sheet closes (Linux and the Apple TV keep the list open and show the music where it now is).
- **With no music in hand.** The first half reads **Play Music On**, "Choose a device, then pick something to play.", offers only the quiet devices, and a press controls the one chosen. The music on the other devices comes first then, since it is what there is to take up.
- **The offer.** While this device is quiet and another plays, a card over the mini player (iPhone, iPad) or a strip over the transport (Mac, Linux) names the song and the device, with **Play Here** and **Control**. Put away, it stays away until that device's music stops. It never shows while this device plays or controls another, nor under a sheet or the open player.
- **Outside the app.** Siri and Shortcuts: **Play Here**, **Play on Device** and **Control Device**. Control Center, the lock screen and the Action button on iPhone and iPad: a **Play Here** control. While an iPhone or iPad controls another device, a Live Activity shows its song with the transport and **Play Here** (not for an Apple TV, for which iOS shows its own), and the widgets show and work that device with "Playing on Kitchen". Handoff: a device that plays shows Flaccy on the person's other Apple devices, and opening it there brings the music along. Mac: **Play On** in the Playback menu, the Dock menu and the menu bar extra; the media keys and Control Center show and drive the device controlled. Linux: the media keys and the desktop's player panel do the same.
- **On the wrist.** **Your Devices** on the Apple Watch lists this iPhone and every other device online with what each plays. A device's page has its song, the scrubber, previous, play and next, the crown for its volume where it has one, and **Play On…**, which moves its music to any other device. The watch asks the iPhone, which answers from a pocket; out of reach, it says so.
- **Controlling.** The player, mini player and transport show the other device's song, position, play state, shuffle, repeat and sleep timer, with "Playing on Kitchen" in the accent where the artist was (the phone's mini player shows the device's symbol and name alone, since the words push the name off a small phone), and every control works it: play and pause, next and previous, seek and skip, volume (the player's own bar on every client, in the cover's accent on iPhone and iPad while it works another device, and greyed out for a device with no level of its own; the side buttons always turn the device in the hand), shuffle, repeat, the sleep timer, Play Next and Add to Queue, and music chosen anywhere in the library starts there. The list shows the other device's **Volume** and **Up Next**, where a tap plays a song, the remove button takes it out, and **Clear** empties it. A control shows at once and the other device's own word follows within a fraction of a second.
- **Songs the other device lacks** are left out and named: "1 song isn't on Kitchen, so it was left out." A move that cannot happen says why, then "The music stays here.": "Kitchen doesn't have these songs.", "Kitchen can't play right now.", "Kitchen couldn't start the music.", "Kitchen didn't answer.", "Kitchen is offline."
- **Losing touch.** A device that goes offline is let go with "Kitchen went offline. This device plays its own music again." A dropped connection keeps control for fifteen seconds, then "Lost touch with Kitchen. This device plays its own music again." and the transport shows this device again. The device the music moved to says "Now playing here, from Studio." Playing something here while controlling another device stops controlling it.
- **States.** No server: "Play your music on any of your devices", "Play On moves what's playing between your iPhone, iPad, Mac and Linux computer, and works every control from any of them. It runs through your own Flaccy Server." with **Set Up Flaccy Server**. Not Pro (Apple): "Play On comes with Flaccy Pro, together with sync between your devices." with **See Flaccy Pro**, never shown by itself. Connecting: "Connecting to arch…". Alone: "No other devices are online", "Open Flaccy on another device connected to arch, and it shows up here."

## 10. Apple TV

Flaccy for Apple TV plays from a Flaccy Server and keeps no music of its own: tvOS gives an app no lasting storage, so what is on the television is a copy of the library that is made again whenever the system clears it. The rule for the whole of it is that nobody types on a remote unless they chose to.

**First launch.** "Your music, on the big screen", over a wall of covers, with three buttons: **Connect to Flaccy Server** (focused), **Play the Sample Album** and **What Is Flaccy Server?**. The sample plays the full player with no server and no account, so the first music is one press away. The guide says what the server is in one screen, with a QR code that opens the setup page on the phone, and stays open: "Leave this open. Your server appears here as soon as it runs."

**Where is your server?** The servers on this network list themselves by name (Bonjour), with their computer's address under each. **Enter an Address** takes a name or an address on Tailscale for a server that is somewhere else, and says where to read it. After a few seconds with nothing found the page says what to check: "Nothing here yet. Is the computer with your music on, with Flaccy Server 1.9 or later? If it shares over Tailscale only, enter its address, or put this line in its configuration file and start it again:" with `lan = true` under it.

**Allow this Apple TV.** Four big digits, "arch is asking on your iPhone, iPad, Mac or Linux computer, wherever Flaccy is open. Check that it shows this number, then choose Allow." and, for a household with no other device yet, the one command to run on the server's computer. The question reaches the other devices at once:

| Where | What it shows |
|---|---|
| iPhone, iPad, Mac | An alert: "Let Living Room in?", "The number is 4821" and "It wants to play your music from arch and share your playlists and plays. Allow it only if it shows 4821 on its screen." with **Allow** and **Don't Allow**. It waits behind whatever is open and is never shown twice; a question that is answered elsewhere, withdrawn or run out takes its alert away. |
| Linux | The same question in a dialog. |
| The server's computer | `flaccy-server device waiting`, then `flaccy-server device allow 4821` |

A server older than 1.9 has no such question, so the television asks for a code from Add a Device (Mac) or `flaccy-server enroll` instead, says which update ends that, and keeps what was typed when the code is wrong.

**Your music is here.** The covers fly in as the server's songs arrive, the count climbs, and the first song can play before the last one has been read. **Shuffle Library** fills the room at once, **Look Around** opens Home.

**What each trouble looks like.** Every one is a whole page or a card with a symbol, a sentence for what failed, one for what to do and a button that does it, focused:

| Situation | What it says | Button |
|---|---|---|
| Nobody answered in ten minutes | Nobody answered in time. Open Flaccy on your iPhone, iPad, Mac or Linux computer, then ask again. | Ask Again |
| Don't Allow | arch said no. Somebody chose Don't Allow. Ask again whenever you are ready. | Ask Again |
| Out of reach while connecting | Can't reach arch, with the same words as section 3 | Try Again |
| Out of reach later | The library stays and the pages work. What is asked of the server says "arch isn't answering. The music goes on as soon as it does." and playing resumes by itself. | |
| Removed from the server | arch no longer knows this Apple TV. Connect again to bring your music back. | Connect to Flaccy Server |
| The system cleared the storage | Apple TV cleared Flaccy's storage to make room. Your music and playlists are safe on arch. The library comes back by itself. | |
| The server has no songs | No music on arch yet. Add music to the folder arch shares. It shows up here by itself. (It looks every fifteen seconds.) | |
| The library cannot be opened | What went wrong, on a page of its own | Try Again |

**At home and away.** A television that joined over the home network learns the server's Tailscale address in the same answer, and the other way round. It tries the addresses it knows by itself when one stops answering, so moving it, or a router that hands out new addresses, needs nothing from the person.

**The remote.** Play/Pause works on every page and starts the library shuffled when nothing is queued. Back always goes one step back, and from a tab's page to the tabs. In the player the clickpad's edges skip, a press on the bar scrubs, and lyrics, the queue and Play On open beside the cover without covering it. Holding a song, an album or a playlist opens its menu.

**The volume.** Flaccy has a level of its own on the television, full until somebody turns it, which every other device can turn while it controls the Apple TV; how loud the television itself is stays with its own remote. A level turned from elsewhere shows for a moment as a bar with its percentage, on whatever page is open and over a resting player, so nobody wonders where the sound went, and music that starts with the level at nothing shows it too. The speaker among the player's buttons names the level and turns it in steps from **100%** to **Mute**; while the television controls another device it turns that one, and it is not there for a device with no level of its own.

**Flaccy Pro.** The free days start with the first of the person's own songs and are shared with their other devices through the App Store purchase alone; one purchase unlocks the television too, and the paywall says so before it shows a price. It is never opened by itself: a locked song says what happened and leads to it when it is pressed. Buying, restoring, a purchase that waits for a parent, a cancelled one and a store that does not answer each have their own words and leave the focus on the next thing to press.

