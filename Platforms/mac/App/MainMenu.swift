import AppKit

/// Builds the full menu bar with the app's keyboard map. Playback and file
/// actions dispatch through the responder chain to `MacAppDelegate`; view
/// items post section/panel notifications the window shell observes.
enum MainMenu {

    static func build() -> NSMenu {
        let mainMenu = NSMenu()
        mainMenu.addItem(appMenuItem())
        mainMenu.addItem(fileMenuItem())
        mainMenu.addItem(editMenuItem())
        mainMenu.addItem(playbackMenuItem())
        mainMenu.addItem(viewMenuItem())
        mainMenu.addItem(windowMenuItem())
        mainMenu.addItem(helpMenuItem())
        return mainMenu
    }

    private static func appMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: "Flaccy")
        menu.addItem(withTitle: String(localized: "About Flaccy"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Settings…"), action: #selector(MacAppDelegate.showSettings(_:)), keyEquivalent: ",")
        menu.addItem(withTitle: RemoteCopy.removeAllDownloads, action: #selector(MacAppDelegate.removeAllDownloads(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        let services = NSMenu(title: String(localized: "Services"))
        let servicesItem = menu.addItem(withTitle: String(localized: "Services"), action: nil, keyEquivalent: "")
        servicesItem.submenu = services
        NSApp.servicesMenu = services
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Hide Flaccy"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = menu.addItem(withTitle: String(localized: "Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(withTitle: String(localized: "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Quit Flaccy"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return submenuItem(menu)
    }

    private static func fileMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "menu.file", defaultValue: "File"))
        let choose = menu.addItem(
            withTitle: String(localized: "Choose Music Folder…"),
            action: #selector(MacAppDelegate.chooseMusicFolder(_:)),
            keyEquivalent: "O"
        )
        choose.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(withTitle: String(localized: "Import Files…"), action: #selector(MacAppDelegate.importFiles(_:)), keyEquivalent: "o")
        menu.addItem(withTitle: PlaylistImportCopy.menuTitle, action: #selector(MacAppDelegate.importPlaylist(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Show Library in Finder"), action: #selector(MacAppDelegate.revealLibraryFolder(_:)), keyEquivalent: "")
        menu.addItem(withTitle: String(localized: "Clean Up Library…"), action: #selector(MacAppDelegate.cleanUpLibrary(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        return submenuItem(menu)
    }

    private static func editMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "Edit"))
        menu.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = menu.addItem(withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Find"), action: #selector(MacAppDelegate.focusSearch(_:)), keyEquivalent: "f")
        return submenuItem(menu)
    }

    private static func playbackMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "Playback"))
        menu.addItem(withTitle: String(localized: "Play/Pause"), action: #selector(MacAppDelegate.togglePlayPause(_:)), keyEquivalent: "")
        let next = menu.addItem(withTitle: String(localized: "Next Track"), action: #selector(MacAppDelegate.nextTrack(_:)), keyEquivalent: rightArrowKey)
        next.keyEquivalentModifierMask = [.command]
        let previous = menu.addItem(withTitle: String(localized: "Previous Track"), action: #selector(MacAppDelegate.previousTrack(_:)), keyEquivalent: leftArrowKey)
        previous.keyEquivalentModifierMask = [.command]
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Toggle Shuffle"), action: #selector(MacAppDelegate.toggleShuffle(_:)), keyEquivalent: "")
        menu.addItem(withTitle: String(localized: "Cycle Repeat Mode"), action: #selector(MacAppDelegate.cycleRepeatMode(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(MacPlayOnMenu.standingItem())
        let equalizer = menu.addItem(withTitle: String(localized: "Equalizer"), action: #selector(MacAppDelegate.toggleEqualizer(_:)), keyEquivalent: "e")
        equalizer.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Love Track"), action: #selector(MacAppDelegate.toggleLove(_:)), keyEquivalent: "l")
        menu.addItem(withTitle: String(localized: "Jump to Current Song"), action: #selector(MacAppDelegate.jumpToCurrentSong(_:)), keyEquivalent: "j")
        menu.addItem(withTitle: TrackInfoCopy.menuTitle, action: #selector(MacAppDelegate.getInfo(_:)), keyEquivalent: "i")
        menu.addItem(withTitle: MacArtworkEditor.menuTitle, action: #selector(MacAppDelegate.editArtwork(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        let volumeUp = menu.addItem(withTitle: String(localized: "Increase Volume"), action: #selector(MacAppDelegate.increaseVolume(_:)), keyEquivalent: upArrowKey)
        volumeUp.keyEquivalentModifierMask = [.command]
        let volumeDown = menu.addItem(withTitle: String(localized: "Decrease Volume"), action: #selector(MacAppDelegate.decreaseVolume(_:)), keyEquivalent: downArrowKey)
        volumeDown.keyEquivalentModifierMask = [.command]
        menu.addItem(.separator())
        menu.addItem(withTitle: SongVolumeCopy.menuTitle, action: #selector(MacAppDelegate.showSongVolume(_:)), keyEquivalent: "")
        let songLouder = menu.addItem(withTitle: SongVolumeCopy.songLouder, action: #selector(MacAppDelegate.songLouder(_:)), keyEquivalent: upArrowKey)
        songLouder.keyEquivalentModifierMask = [.command, .shift]
        let songQuieter = menu.addItem(withTitle: SongVolumeCopy.songQuieter, action: #selector(MacAppDelegate.songQuieter(_:)), keyEquivalent: downArrowKey)
        songQuieter.keyEquivalentModifierMask = [.command, .shift]
        return submenuItem(menu)
    }

    private static func viewMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "View"))
        let sections: [(SidebarSection, String)] = [
            (.home, "1"), (.discover, "8"), (.albums, "2"), (.songs, "3"), (.artists, "4"), (.genres, "6"), (.playlists, "5"),
        ]
        for (section, key) in sections {
            let item = menu.addItem(
                withTitle: section.title,
                action: #selector(MacAppDelegate.showSection(_:)),
                keyEquivalent: key
            )
            item.tag = section.rawValue
        }
        menu.addItem(withTitle: HomeCopy.customizeHomeMenu, action: #selector(MacAppDelegate.customizeHome(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Toggle Queue"), action: #selector(MacAppDelegate.toggleQueue(_:)), keyEquivalent: "k")
        let lyrics = menu.addItem(withTitle: String(localized: "Toggle Lyrics"), action: #selector(MacAppDelegate.toggleLyrics(_:)), keyEquivalent: "L")
        lyrics.keyEquivalentModifierMask = [.command, .shift]
        let floating = menu.addItem(withTitle: FloatingLyricsCopy.title, action: #selector(MacAppDelegate.toggleFloatingLyrics(_:)), keyEquivalent: "l")
        floating.keyEquivalentModifierMask = [.command, .option]
        let notes = menu.addItem(withTitle: BehindTheSongCopy.sectionTitle, action: #selector(MacAppDelegate.toggleBehindTheSong(_:)), keyEquivalent: "N")
        notes.keyEquivalentModifierMask = [.command, .shift]
        let nowPlaying = menu.addItem(withTitle: String(localized: "Now Playing"), action: #selector(MacAppDelegate.toggleNowPlaying(_:)), keyEquivalent: "F")
        nowPlaying.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Zoom In"), action: #selector(MacAppDelegate.zoomIn(_:)), keyEquivalent: "=")
        menu.addItem(withTitle: String(localized: "Zoom Out"), action: #selector(MacAppDelegate.zoomOut(_:)), keyEquivalent: "-")
        menu.addItem(withTitle: String(localized: "Actual Size"), action: #selector(MacAppDelegate.zoomReset(_:)), keyEquivalent: "0")
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Toggle Sidebar"), action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "s")
            .keyEquivalentModifierMask = [.command, .control]
        return submenuItem(menu)
    }

    private static func windowMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "Window"))
        menu.addItem(withTitle: String(localized: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        menu.addItem(withTitle: String(localized: "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Bring All to Front"), action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        NSApp.windowsMenu = menu
        return submenuItem(menu)
    }

    private static func helpMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "Help"))
        menu.addItem(withTitle: String(localized: "Flaccy Help"), action: #selector(NSApplication.showHelp(_:)), keyEquivalent: "?")
        NSApp.helpMenu = menu
        return submenuItem(menu)
    }

    private static func submenuItem(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem()
        item.submenu = menu
        return item
    }

    private static var rightArrowKey: String { functionKey(NSRightArrowFunctionKey) }
    private static var leftArrowKey: String { functionKey(NSLeftArrowFunctionKey) }
    private static var upArrowKey: String { functionKey(NSUpArrowFunctionKey) }
    private static var downArrowKey: String { functionKey(NSDownArrowFunctionKey) }

    private static func functionKey(_ code: Int) -> String {
        UnicodeScalar(UInt16(code)).map { String(Character($0)) } ?? ""
    }
}
