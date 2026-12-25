import MidgarCore
#if DEBUG
import AppKit
import FlaccyCore

extension DebugDrive {

    /// Walks Discover's screens and captures each as `flaccy-shot-discover-<size>-<screen>`. `screens` is a list with
    /// semicolons: `page[:family]`, `album[:title]`, `wall:<wall>`, `filters:<wall>`, `search:<words>` and `get[:title]`,
    /// each with `@0.5` after it to stand halfway down, `home` for Today's Album on Home, `artist:<name>` for what the
    /// library lacks of theirs, `find:<words>` for a search of the albums, `find-discover:<words>` for the same words taken
    /// to Discover, and `wantlist[:<title>]`, which presses the line of that name. `no:<title>` chooses Not Interested in
    /// that album's menu and `undo` takes it back in the note that follows. `section:<albums|songs|…>` goes to another
    /// section, `offer` has another device play from there on, so the strip with Play Here stands under every screen after
    /// it, `hover` puts the pointer over the second album of every shelf and line of every list on the screen before
    /// it, `hear[:<title>]` plays that album's previews from there on and `pause` pauses them or goes on, `arrival`, as the
    /// first of the list, captures the page twice a second while it loads, and `keys:<key> <key> …` presses keys on the
    /// screen before it, `down`, `return`, `tab`, `back-tab`, `cmd-f`, a letter and their like, and logs what had them after
    /// each. `drag:<W>x<H>` pulls the window's corner to that size and back and logs what its frames cost.
    /// `--shot-discover-sizes 1000x640,1440x900` captures them all at each size, and `--shot-discover-look light` or `dark` in
    /// that look. A window wider than its display is captured as far as the display goes and drawn whole beside it.
    static func shootDiscover(_ screens: String, window: NSWindow?) async {
        if let look = value(after: "--shot-discover-look") { NSApp.appearance = NSAppearance(named: look == "light" ? .aqua : .darkAqua) }
        show(.discover)
        window?.orderFront(nil)
        try? await Task.sleep(for: .seconds(1))
        DiscoverStore.shared.open()
        if screens.hasPrefix("arrival") { await captureArrival(of: window) }
        await DiscoverStore.shared.settle()
        try? await Task.sleep(for: .seconds(1))
        for size in value(after: "--shot-discover-sizes")?.split(separator: ",").map(String.init) ?? [""] {
            if !size.isEmpty { resize(window, to: size) }
            standInSight(window)
            let screens = screens.split(separator: ";").map(String.init)
            for (place, screen) in screens.enumerated() {
                let popover = await showDiscover(screen, in: window)
                let slug = screen.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
                let name = "flaccy-shot-discover-\(size.isEmpty ? "window" : size)-\(place)-\(slug)"
                if popover { capture(window: window, popover: window?.childWindows?.last, name: name) } else { capture(window: window, name: name) }
                let staysOpen = screens.dropFirst(place + 1).first?.hasPrefix("keys:") == true
                if !staysOpen { window?.childWindows?.forEach { $0.close() } }
                drawWhole(window, name: "\(name)-whole")
            }
        }
        MidgarLog.info("DISCOVER SHOTS DONE", category: .general)
    }

    /// Captures the page every half second while its files come in, for a server that answers slowly.
    private static func captureArrival(of window: NSWindow?) async {
        standInSight(window)
        for moment in 0..<16 {
            try? await Task.sleep(for: .milliseconds(500))
            capture(window: window, name: String(format: "flaccy-shot-discover-arrival-%02d", moment))
        }
    }

    /// Opens an album and plays its songs as previews, which go on under every screen after it.
    private static func hear(_ title: String, in window: NSWindow?) async -> Bool {
        guard let album = DiscoverDemo.album(title), let stack = findStack(window: window), let page = stack.stack.first as? MacDiscoverViewController else {
            return miss("hear:\(title)")
        }
        show(.discover)
        page.demoActions.open(album)
        try? await Task.sleep(for: .seconds(2.5))
        (stack.topViewController as? MacDiscoverAlbumViewController)?.demoHear()
        try? await Task.sleep(for: .seconds(2.5))
        return false
    }

    /// Moves the window to its display's upper corner, since only what is on a display is captured.
    private static func standInSight(_ window: NSWindow?) {
        guard let window, let room = window.screen?.visibleFrame else { return }
        window.setFrameTopLeftPoint(NSPoint(x: room.minX, y: room.maxY))
    }

    /// Has a window that is wider than its display draw itself, since the capture ends where the display does. Its glass
    /// stays empty in such a picture; what it is for is where everything stands.
    private static func drawWhole(_ window: NSWindow?, name: String) {
        guard let window, let room = window.screen?.visibleFrame, window.frame.width > room.width, let data = cachedDisplayPNG(window) else { return }
        try? data.write(to: pictureURL(name))
    }

    /// Puts one screen up and answers whether a popover of it is to be captured with the window.
    private static func showDiscover(_ screen: String, in window: NSWindow?) async -> Bool {
        let (what, share) = parted(screen, at: "@")
        let (kind, value) = parted(what, at: ":")
        switch kind {
        case "artist": return await showLacking(of: value, in: window)
        case "find", "find-discover": return await find(value, inDiscover: kind == "find-discover", in: window)
        case "wantlist": return await showWantlist(value, in: window)
        case "keys": return await press(value, in: window)
        case "undo": return await takeBack(screen, in: window)
        case "hover":
            hover(in: window?.contentView)
            try? await Task.sleep(for: .seconds(1))
            return false
        case "drag":
            await drag(window, to: value)
            return false
        case "offer":
            await PlayOnStage.pose(controlling: false)
            try? await Task.sleep(for: .seconds(1))
            return false
        case "arrival": return false
        case "hear": return await hear(value, in: window)
        case "pause":
            PreviewPlayer.shared.obey(.toggle)
            try? await Task.sleep(for: .seconds(1))
            return false
        case "section":
            SidebarSection.allCases.first { String(describing: $0) == value }.map(show)
            try? await Task.sleep(for: .seconds(2))
            return false
        case "home":
            show(.home)
            return await showHome(in: window)
        default: show(.discover)
        }
        guard let stack = findStack(window: window), let page = stack.stack.first as? MacDiscoverViewController else { return false }
        LibrarySearchState.requestClear()
        stack.popToRoot()
        page.demoNarrow(to: kind == "page" ? DiscoverDemo.family(value) : nil)
        page.demoScroll(to: 0)
        try? await Task.sleep(for: .milliseconds(300))
        var hasPopover = false
        switch kind {
        case "album", "get":
            guard let album = DiscoverDemo.album(value) else { return miss(screen) }
            page.demoActions.open(album)
            try? await Task.sleep(for: .seconds(2.5))
            if kind == "get", let detail = stack.topViewController as? MacDiscoverAlbumViewController {
                detail.demoGet()
                try? await Task.sleep(for: .seconds(1))
                hasPopover = true
            }
        case "wall", "filters":
            guard let wall = DiscoverDemo.wall(value) else { return miss(screen) }
            page.demoActions.open(wall)
            try? await Task.sleep(for: .seconds(1.5))
            if kind == "filters", let hung = stack.topViewController as? MacDiscoverWallViewController {
                hung.demoShowFilters()
                try? await Task.sleep(for: .seconds(1))
                hasPopover = true
            }
        case "search":
            LibrarySearchState.update(value)
            try? await Task.sleep(for: .seconds(2))
        case "no", "own", "unown":
            let words = kind == "no" ? DiscoverCopy.notInterested : DiscoverCopy.own(kind == "unown")
            guard let menu = DiscoverDemo.album(value).map({ page.demoActions.menu(for: $0, from: page.view) }),
                  let item = menu.items.firstIndex(where: { $0.title == words }) else { return miss(screen) }
            menu.performActionForItem(at: item)
        default:
            break
        }
        if let share = Double(share) { scrollDiscover(stack.topViewController, to: share) }
        try? await Task.sleep(for: .seconds(1.5))
        MidgarLog.info("DebugDrive: Discover shows \(screen)", category: .general)
        return hasPopover
    }

    /// Presses keys one after another, each as if it had come from the keyboard.
    private static func press(_ keys: String, in window: NSWindow?) async -> Bool {
        let codes: [String: (code: UInt16, words: String)] = [
            "down": (125, "\u{F701}"), "up": (126, "\u{F700}"), "left": (123, "\u{F702}"), "right": (124, "\u{F703}"), "return": (36, "\r"),
            "tab": (48, "\t"), "back-tab": (48, "\u{19}"), "escape": (53, "\u{1B}"), "space": (49, " "), "cmd-f": (3, "f"), "page-down": (121, "\u{F72D}"),
        ]
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(400))
        for name in keys.split(separator: " ").map(String.init) {
            guard let key = codes[name] ?? (name.count == 1 ? (0, name) : nil) else { return miss("keys:\(name)") }
            let front = NSApp.keyWindow
            for kind in [NSEvent.EventType.keyDown, .keyUp] {
                let event = NSEvent.keyEvent(
                    with: kind, location: .zero, modifierFlags: name.hasPrefix("cmd-") ? .command : name.hasPrefix("back-") ? .shift : [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: front?.windowNumber ?? 0, context: nil, characters: key.words, charactersIgnoringModifiers: key.words,
                    isARepeat: false, keyCode: key.code
                )
                event.map { NSApp.postEvent($0, atStart: false) }
            }
            try? await Task.sleep(for: .milliseconds(450))
            let keyed = NSApp.keyWindow.map { held($0.firstResponder) + ($0 === window ? "" : ", in a popover") }
            MidgarLog.info("DebugDrive: \(name) leaves the keys with \(keyed ?? "another app")", category: .general)
        }
        try? await Task.sleep(for: .seconds(1.5))
        return window?.childWindows?.isEmpty == false
    }

    /// What has the keys, by its kind and by what it says.
    private static func held(_ responder: NSResponder?) -> String {
        guard let responder else { return "nothing" }
        let words = (responder as? NSView)?.accessibilityLabel() ?? ""
        return words.isEmpty ? "\(type(of: responder))" : "\(type(of: responder)) “\(words.prefix(60))”"
    }

    /// Presses the button of the note that offers to take the last thing back.
    private static func takeBack(_ screen: String, in window: NSWindow?) async -> Bool {
        guard let button = button(titled: String(localized: "Undo"), in: window?.contentView) else { return miss(screen) }
        button.performClick(nil)
        try? await Task.sleep(for: .seconds(1.5))
        return false
    }

    private static func button(titled title: String, in view: NSView?) -> NSButton? {
        if let button = view as? NSButton, button.title == title || button.attributedTitle.string == title { return button }
        return view?.subviews.lazy.compactMap { button(titled: title, in: $0) }.first
    }

    /// Has every shelf, wall and list show what it shows under the pointer.
    private static func hover(in view: NSView?) {
        guard let view, !view.isHiddenOrHasHiddenAncestor else { return }
        (view as? MacDiscoverShelfView)?.demoHover()
        let tiles = view.subviews.compactMap { $0 as? MacDiscoverTile }.filter { !$0.isHidden }
        if tiles.count > 1 { tiles[1].setHovered(true) }
        for part in view.subviews { hover(in: part) }
    }

    /// Pulls the window's corner to `size` and back in steps of a frame, as a hand does, and logs how many instructions the
    /// app ran to lay the window out and draw it at each. That number stays the same however busy the Mac is.
    private static func drag(_ window: NSWindow?, to size: String) async {
        let goal = size.split(separator: "x").compactMap { Double($0) }
        guard let window, goal.count == 2 else { return }
        let start = window.frame
        let steps = 40
        var spent: [Double] = []
        for step in 1...steps * 2 {
            let share = 1 - abs(Double(steps - step)) / Double(steps)
            let height = start.height + (goal[1] - start.height) * share
            let width = start.width + (goal[0] - start.width) * share
            let before = instructions
            window.setFrame(NSRect(x: start.minX, y: start.maxY - height, width: width, height: height), display: true)
            CATransaction.flush()
            spent.append(Double(instructions - before) / 1_000_000)
            try? await Task.sleep(for: .milliseconds(8))
        }
        let ranked = spent.sorted().map { Int($0) }
        MidgarLog.info(
            "DebugDrive: drag to \(size) ran \(ranked[ranked.count / 2]) million instructions a frame, \(ranked[ranked.count - 1]) at most",
            category: .general)
    }

    private static var instructions: UInt64 {
        var usage = rusage_info_v4()
        withUnsafeMutablePointer(to: &usage) { usage in
            _ = usage.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return usage.ri_instructions
    }

    private static func show(_ section: SidebarSection) {
        NotificationCenter.default.post(name: .flaccyShowSection, object: nil, userInfo: [SectionNotificationKey.section: section.rawValue])
    }

    /// Scrolls Home to the album of the day, once it has had the time to tell how its story begins.
    private static func showHome(in window: NSWindow?) async -> Bool {
        try? await Task.sleep(for: .seconds(3))
        guard let home: MacHomeViewController = findController(in: window?.contentViewController) else { return miss("home") }
        home.demoShowTodaysAlbum()
        try? await Task.sleep(for: .seconds(1.5))
        return false
    }

    /// Opens an artist's page and scrolls it to the shelf of what the library lacks.
    private static func showLacking(of artist: String, in window: NSWindow?) async -> Bool {
        LibraryNavigator.revealArtist(artist)
        try? await Task.sleep(for: .seconds(5))
        guard let page = findStack(window: window)?.topViewController as? ArtistDetailViewController else { return miss("artist:\(artist)") }
        page.demoShowLacking()
        try? await Task.sleep(for: .seconds(2.5))
        return false
    }

    /// Types into the search field on Albums and, with `inDiscover`, turns the switch beside it.
    private static func find(_ words: String, inDiscover: Bool, in window: NSWindow?) async -> Bool {
        show(.albums)
        try? await Task.sleep(for: .seconds(1))
        let field = window?.toolbar?.items.lazy.compactMap { $0 as? NSSearchToolbarItem }.first?.searchField
        field?.stringValue = words
        LibrarySearchState.update(words)
        try? await Task.sleep(for: .seconds(1))
        if inDiscover { LibraryNavigator.search(in: .discover) }
        try? await Task.sleep(for: .seconds(2.5))
        return false
    }

    private static func showWantlist(_ title: String, in window: NSWindow?) async -> Bool {
        show(.wantlist)
        try? await Task.sleep(for: .seconds(3))
        guard !title.isEmpty else { return false }
        guard let page: WantlistViewController = findController(in: window?.contentViewController), let line = line(naming: title, in: page.view) else {
            return miss("wantlist:\(title)")
        }
        line.clickAction?()
        try? await Task.sleep(for: .seconds(3))
        return false
    }

    private static func line(naming title: String, in view: NSView) -> ClickableStackView? {
        if let line = view as? ClickableStackView, line.firstLabel(saying: title) != nil { return line }
        return view.subviews.lazy.compactMap { line(naming: title, in: $0) }.first
    }

    private static func scrollDiscover(_ screen: NSViewController?, to share: Double) {
        (screen as? MacDiscoverViewController)?.demoScroll(to: share)
        (screen as? MacDiscoverAlbumViewController)?.demoScroll(to: share)
        (screen as? MacDiscoverWallViewController)?.demoScroll(to: share)
    }

    private static func miss(_ screen: String) -> Bool {
        MidgarLog.error("DebugDrive: Discover has nothing for \(screen)", category: .general)
        return false
    }

    private static func parted(_ text: String, at mark: Character) -> (String, String) {
        let parts = text.split(separator: mark, maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        return (parts[0], parts.count > 1 ? parts[1] : "")
    }
}

private extension NSView {

    func firstLabel(saying text: String) -> NSTextField? {
        if let label = self as? NSTextField, label.stringValue == text { return label }
        return subviews.lazy.compactMap { $0.firstLabel(saying: text) }.first
    }
}
#endif
