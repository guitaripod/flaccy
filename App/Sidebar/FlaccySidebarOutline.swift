import FlaccyCore
import MidgarStage
import MidgarUI
import UIKit

/// What Flaccy's sidebars list. The iPad's (`PadSidebar`) builds its tabs from the places here and the iPhone's
/// (`FlaccySidebar`) lists the same ones with the same ids, words and symbols, then adds the song in hand, a shelf of
/// Flaccy Pro on its stage under the places, the albums played last, the tools people otherwise reach through Settings
/// or the Library's menus, and the Flaccy Server.
enum FlaccySidebarOutline {

    struct Place: Equatable {
        let id: String
        let title: String
        let symbol: String
        /// The symbol's colour in the iPhone's sidebar, so the eye finds a place by hue before it reads the word.
        var tint: UIColor? = nil
    }

    enum Identifier {
        static let places = "places"
        static let more = "more"
        static let cards = "cards"
        static let nowPlaying = "nowPlaying"
        static let recent = "recent"
        /// An album on the Recently Played shelf, as `recent.album\n<title>\n<artist>`, which `album(of:)` reads back.
        static let albumPrefix = "recent.album\n"
        static let yearInMusic = "explore.yearInMusic"
        static let equalizer = "equalizer"
        static let playlistMaker = "playlistMaker"
        static let wifiTransfer = "wifiTransfer"
        static let settings = "settings"
        static let server = "server"
        static let serverSetup = "serverSetup"
        static let pro = "pro"
        static let proStage = "proStage"
    }

    /// Everything the iPhone's sidebar is made from, read at once so the content is a plain function of it.
    struct Facts {
        var state: EntitlementState
        var allowsPlayback = true
        var lifetime: PurchaseOffer?
        var song: Song?
        var recentAlbums: [Album] = []
        var playlists: [Place] = []
        var makesPlaylists = false
        var server: Server?
        var offersServerSetup = false
        var version = ""
        /// The way to the bug board, which says so when an answer waits there.
        var board: MidgarSidebarItem?
        /// The ring of an owner who has passes to give or to look after.
        var passes: MidgarSidebarItem?
        /// The colours of the playing song's cover, which an owner's floor plays the song in.
        var coverColours: [MidgarHeroColor]?
    }

    struct Song {
        var title: String
        var artist: String
        var elapsed: TimeInterval
        var duration: TimeInterval
        var isPlaying: Bool
        var art: MidgarSidebarArt
    }

    struct Album: Equatable {
        var title: String
        var artist: String
    }

    struct Server {
        var name: String
        var status: SyncStatus
        var row: FlaccyServerRowModel
    }

    static var home: Place { Place(id: AppTabBarController.Destination.home.rawValue, title: HomeCopy.home, symbol: "house.fill", tint: .systemBlue) }
    static var discover: Place { Place(id: AppTabBarController.Destination.discover.rawValue, title: DiscoverCopy.discover, symbol: "sparkles", tint: .systemPurple) }
    static var recap: Place { Place(id: AppTabBarController.Destination.recap.rawValue, title: String(localized: "Recap"), symbol: "chart.bar.xaxis", tint: .systemGreen) }
    static var search: Place { Place(id: AppTabBarController.Destination.search.rawValue, title: String(localized: "Search"), symbol: "magnifyingglass", tint: .systemTeal) }
    static var library: Place { Place(id: PadSidebar.Identifier.libraryGroup, title: String(localized: "Library"), symbol: "square.stack.fill") }
    static var playlists: Place { Place(id: PadSidebar.Identifier.playlistsGroup, title: String(localized: "Playlists"), symbol: "music.note.list") }
    static var explore: Place { Place(id: PadSidebar.Identifier.exploreGroup, title: String(localized: "Explore"), symbol: "binoculars") }
    static var wantlist: Place { Place(id: PadSidebar.Identifier.wantlist, title: String(localized: "Wantlist"), symbol: "sparkles.rectangle.stack", tint: .systemYellow) }
    static var listeningGuide: Place { Place(id: PadSidebar.Identifier.listeningGuide, title: String(localized: "Listening Guide"), symbol: "book", tint: .systemBrown) }
    static var yearInMusic: Place { Place(id: Identifier.yearInMusic, title: String(localized: "Year in Music"), symbol: "calendar.badge.clock", tint: .systemRed) }

    static var pivots: [Place] {
        LibraryViewModel.Segment.allCases.map {
            Place(id: PadSidebar.Identifier.pivot($0), title: $0.title, symbol: $0.symbolName, tint: tint(of: $0))
        }
    }

    /// Each of the Library's views in a colour of its own.
    static func tint(of segment: LibraryViewModel.Segment) -> UIColor {
        switch segment {
        case .albums: .systemOrange
        case .songs: .systemPink
        case .artists: .systemPurple
        case .genres: .systemMint
        case .playlists: .systemIndigo
        }
    }

    static func playlist(_ id: Int64, named name: String) -> Place {
        Place(id: PadSidebar.Identifier.playlist(id), title: name, symbol: playlists.symbol, tint: tint(of: .playlists))
    }

    /// The key of a song's cover, which `cover(of:)` reads back.
    static func coverArt(album: String, artist: String) -> MidgarSidebarArt {
        MidgarSidebarArt("cover\n\(album)\n\(artist)", shape: .cover)
    }

    /// The key of an album's cover on the shelf, read from the artwork cache's thumbnail tier, as the Library's grid is.
    static func thumbnailArt(album: String, artist: String) -> MidgarSidebarArt {
        MidgarSidebarArt("thumb\n\(album)\n\(artist)", shape: .cover)
    }

    static func cover(of art: MidgarSidebarArt) -> (album: String, artist: String, isThumbnail: Bool)? {
        let parts = art.key.components(separatedBy: "\n")
        guard parts.count == 3, parts[0] == "cover" || parts[0] == "thumb" else { return nil }
        return (parts[1], parts[2], parts[0] == "thumb")
    }

    static func albumID(_ album: Album) -> String {
        Identifier.albumPrefix + album.title + "\n" + album.artist
    }

    static func album(of id: String) -> Album? {
        guard id.hasPrefix(Identifier.albumPrefix) else { return nil }
        let parts = id.dropFirst(Identifier.albumPrefix.count).components(separatedBy: "\n")
        guard parts.count == 2 else { return nil }
        return Album(title: parts[0], artist: parts[1])
    }

    static func content(_ facts: Facts) -> MidgarSidebarContent {
        var sections = [MidgarSidebarSection(id: Identifier.places, items: lead(facts) + [home, discover, recap, search].map(row))]
        if let pro = proStage(facts) { sections.append(MidgarSidebarSection(id: Identifier.proStage, items: [pro])) }
        if let shelf = recentShelf(facts) { sections.append(shelf) }
        sections.append(MidgarSidebarSection(id: library.id, title: library.title, items: pivots.map(row)))
        if !facts.playlists.isEmpty {
            sections.append(MidgarSidebarSection(id: playlists.id, title: playlists.title, items: facts.playlists.map(row)))
        }
        sections.append(MidgarSidebarSection(id: explore.id, title: explore.title, items: [wantlist, listeningGuide, yearInMusic].map(row)))
        sections.append(MidgarSidebarSection(id: Identifier.more, title: String(localized: "More"), items: tools(facts)))
        let cards = cards(facts)
        if !cards.isEmpty { sections.append(MidgarSidebarSection(id: Identifier.cards, items: cards)) }
        return MidgarSidebarContent(
            header: MidgarSidebarHeader(name: "Flaccy", subtitle: planLine(facts.state)),
            sections: sections,
            footer: MidgarSidebarFooter(text: "Flaccy \(facts.version)", symbol: "waveform"),
            floor: ownedFloor(facts)
        )
    }

    /// Flaccy Pro's light at the sidebar's floor for someone who owns it: the song that plays, in its cover's colours.
    private static func ownedFloor(_ facts: Facts) -> MidgarHeroLook? {
        if case .purchased = facts.state { PaywallHeroStage.floorLook(cover: facts.coverColours) } else { nil }
    }

    /// The plan, never a price: the header opens Settings, not the paywall.
    static func planLine(_ state: EntitlementState) -> String {
        switch state {
        case .purchased(.lifetime): String(localized: "Lifetime member")
        case .purchased(.monthly), .purchased(.yearly): String(localized: "Flaccy Pro")
        case .trialNotStarted: String(localized: "Your \(TrialRunway.lengthDays)-day free trial starts with your own music")
        case .trial(let daysRemaining) where daysRemaining <= TrialRunway.runwayBannerAtDaysRemaining: PaywallCopy.lastDayLine
        case .trial(let daysRemaining): String(localized: "Trial · \(daysRemaining) days left").dotsKept
        case .expired: String(localized: "Your free trial has ended")
        case .secondLookReady: String(localized: "Welcome back · \(TrialRunway.lengthDays) free days").dotsKept
        }
    }

    private static func row(_ place: Place) -> MidgarSidebarItem {
        .row(place.id, title: place.title, symbol: place.symbol, tint: place.tint.map(MidgarColor.init))
    }

    /// The song in hand, playing or paused, with how far in it is; locked once the trial has ended, as playing is.
    private static func lead(_ facts: Facts) -> [MidgarSidebarItem] {
        guard let song = facts.song else { return [] }
        let progress = song.duration > 0 ? min(max(song.elapsed / song.duration, 0), 1) : nil
        let lead = MidgarSidebarLead(
            action: song.isPlaying ? String(localized: "Now Playing") : String(localized: "Resume"),
            title: song.title,
            detail: song.artist,
            progress: progress,
            art: song.art,
            shape: .square,
            placeholderSymbol: "music.note",
            isLive: song.isPlaying
        )
        return [MidgarSidebarItem(id: Identifier.nowPlaying, kind: .lead(lead), access: access(facts, feature: Identifier.nowPlaying))]
    }

    /// The albums played last as covers side by side, the one playing now marked live; none until something was played.
    private static func recentShelf(_ facts: Facts) -> MidgarSidebarSection? {
        guard !facts.recentAlbums.isEmpty else { return nil }
        let title = String(localized: "Recently Played")
        let playing = facts.song.flatMap { song in song.isPlaying ? cover(of: song.art).map { Album(title: $0.album, artist: $0.artist) } : nil }
        let covers = facts.recentAlbums.prefix(coversAcross).map { album in
            MidgarSidebarItem.row(
                albumID(album), title: album.title, symbol: "square.stack", art: thumbnailArt(album: album.title, artist: album.artist),
                subtitle: album.artist, isLive: album == playing
            )
        }
        return MidgarSidebarSection(id: Identifier.recent, title: title, items: [.shelf(Identifier.recent, title: title, items: covers)])
    }

    /// The tools on tiles of their own colours, as Settings marks its places. Make a Playlist only where the model
    /// features work, locked once the trial has ended, as its own screen is.
    private static func tools(_ facts: Facts) -> [MidgarSidebarItem] {
        var items: [MidgarSidebarItem] = [
            .row(Identifier.equalizer, title: String(localized: "Equalizer"), symbol: "slider.vertical.3", tint: ToolTint.equalizer, symbolStyle: .tile),
        ]
        if facts.makesPlaylists {
            items.append(.row(
                Identifier.playlistMaker, title: PlaylistMakerCopy.title, symbol: "wand.and.stars",
                access: access(facts, feature: Identifier.playlistMaker), tint: ToolTint.playlistMaker, symbolStyle: .tile
            ))
        }
        items.append(.row(Identifier.wifiTransfer, title: WiFiTransferCopy.title, symbol: "wifi", tint: ToolTint.wifiTransfer, symbolStyle: .tile))
        items.append(.row(Identifier.settings, title: String(localized: "Settings"), symbol: "gearshape.fill", tint: ToolTint.settings, symbolStyle: .tile))
        return items
    }

    /// Each tool's tile, in the colours iOS gives the same kind of place.
    private enum ToolTint {
        static let equalizer = MidgarColor(hex: 0xFF9500)
        static let playlistMaker = MidgarColor(hex: 0xAF52DE)
        static let wifiTransfer = MidgarColor(hex: 0x007AFF)
        static let settings = MidgarColor(hex: 0x8E8E93)
    }

    /// How many covers stand across the panel on the Recently Played shelf.
    static let coversAcross = 3
    /// How many of the albums played last the Flaccy Pro stage hangs, and so how many albums the sidebar reads.
    static let coversInHand = 5

    private static func access(_ facts: Facts, feature: String) -> MidgarSidebarItem.Access {
        facts.allowsPlayback ? .open : .locked(feature: feature)
    }

    /// The way to the bug board, then an owner's passes, then the Flaccy Server at a glance once one is connected, or the way to set one up until the person has a server or
    /// closed the suggestion.
    private static func cards(_ facts: Facts) -> [MidgarSidebarItem] {
        var cards = [facts.board, facts.passes].compactMap(\.self)
        if let server = facts.server {
            let health = health(server.status)
            var tallies = [server.row.songs]
            if let devices = server.row.deviceCount { tallies.append(FlaccyServerRowModel.devices(devices)) }
            let status = MidgarSidebarStatus(
                symbol: "server.rack", health: health, title: server.name, status: server.row.statusLine,
                isAlarming: health == .trouble, tallies: tallies
            )
            cards.append(MidgarSidebarItem(id: Identifier.server, kind: .status(status)))
        } else if facts.offersServerSetup {
            let offer = MidgarSidebarOffer(
                symbol: "server.rack", title: String(localized: "Flaccy Server"),
                body: String(localized: "Your own server, streamed or kept offline"), action: String(localized: "Show Me How")
            )
            cards.append(MidgarSidebarItem(id: Identifier.serverSetup, kind: .offer(offer)))
        }
        return cards
    }

    /// Flaccy Pro on the paywall's stage, to everyone who has not bought it: the albums they played last as a hand of
    /// covers, each naming one thing Pro keeps as it comes to the front, and the days left or the price under See Plans.
    /// Before the trial has started it says what Flaccy is and that the free days start with the person's own music,
    /// with no price, since a nudge to buy has no place before a song of their own has played. A library with no covers
    /// yet hangs the waveform.
    private static func proStage(_ facts: Facts) -> MidgarSidebarItem? {
        if case .purchased = facts.state { return nil }
        let benefits = PaywallCopy.features.map(\.title)
        let cards = facts.recentAlbums.prefix(coversInHand).enumerated().map { place, album in
            MidgarSidebarPremium.Card(
                coverArt(album: album.title, artist: album.artist), caption: benefits.isEmpty ? nil : benefits[place % benefits.count]
            )
        }
        if facts.state == .trialNotStarted {
            let stage = MidgarSidebarPremium(
                name: String(localized: "Flaccy Pro"), symbol: "waveform", title: ShowcaseCopy.tagline, body: PaywallCopy.trialStartsLine,
                action: ShowcaseCopy.seePlans, look: PaywallHeroStage.sidebarLook, cards: cards
            )
            return MidgarSidebarItem(id: Identifier.pro, kind: .premium(stage))
        }
        guard let detail = PaywallCopy.settingsSentence(state: facts.state, lifetime: facts.lifetime) else { return nil }
        let stage = MidgarSidebarPremium(
            name: String(localized: "Flaccy Pro"), symbol: "waveform", title: HomeCopy.keepListeningTitle, body: PaywallCopy.subhead,
            action: ShowcaseCopy.seePlans, detail: detail, look: PaywallHeroStage.sidebarLook, cards: cards
        )
        return MidgarSidebarItem(id: Identifier.pro, kind: .premium(stage))
    }

    static func health(_ status: SyncStatus) -> MidgarSidebarStatus.Health {
        switch status {
        case .upToDate, .syncing: .good
        case .notConnected, .paused, .offline, .notPro, .listenOnly, .awaitingApproval: .asking
        case .unreachable, .appNeedsUpdate, .serverNeedsUpdate, .serverDiskFull, .serverClockWrong, .deviceRemoved, .keyChanged: .trouble
        }
    }
}
