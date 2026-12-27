import FlaccyCore
import MidgarStage
import MidgarUI
import XCTest
@testable import flaccy

/// The iPhone's sidebar lists every place the iPad's does, in the same order, and sells only what an ended trial
/// already locks: the song in hand and Make a Playlist, with Flaccy Pro on its stage under the places only once the trial
/// has started.
nonisolated final class FlaccySidebarOutlineTests: XCTestCase {

    private typealias ID = FlaccySidebarOutline.Identifier

    @MainActor func testThePhoneListsEveryPlaceThePadListsInTheSameOrder() {
        let tabs = AppTabBarController()
        let pad = PadSidebar(tabs: tabs)
        let playlists = [FlaccySidebarOutline.playlist(7, named: "Road"), FlaccySidebarOutline.playlist(9, named: "Rain")]
        let padGroups = [pad.libraryGroup, pad.playlistsGroup, pad.exploreGroup].flatMap { group in
            [group.identifier] + (group === pad.playlistsGroup ? playlists.map(\.id) : group.children.map(\.identifier))
        }
        let phoneTabs = [AppTabBarController.Destination.home, .discover, .recap].map(\.rawValue)
        XCTAssertEqual(tabs.tabs.prefix(4).map(\.identifier), [phoneTabs[0], pad.libraryGroup.identifier, phoneTabs[1], phoneTabs[2]])

        let phone = ids(FlaccySidebarOutline.content(facts(.trial(daysRemaining: 5), playlists: playlists)))
        XCTAssertTrue(isInOrder(phoneTabs + [FlaccySidebarOutline.search.id] + padGroups, within: phone), "\(phone)")
        XCTAssertEqual(PadSidebar.Identifier.playlist(7), playlists[0].id)
        XCTAssertEqual(pad.libraryGroup.children.map(\.title), FlaccySidebarOutline.pivots.map(\.title))
        XCTAssertEqual(Set(phone).count, phone.count)
    }

    /// Every place wears a colour, and no two places in one section share one; a person's playlists share the
    /// Playlists view's.
    @MainActor func testEveryPlaceWearsItsOwnColourInItsSection() {
        let playlists = [FlaccySidebarOutline.playlist(7, named: "Road"), FlaccySidebarOutline.playlist(9, named: "Rain")]
        let content = FlaccySidebarOutline.content(facts(.trial(daysRemaining: 5), playlists: playlists))
        let placeSections = [ID.places, FlaccySidebarOutline.library.id, FlaccySidebarOutline.explore.id]
        for section in content.sections where placeSections.contains(section.id) {
            let tints = section.items.compactMap { item -> MidgarColor?? in
                if case .row(let row) = item.kind { row.tint } else { nil }
            }
            XCTAssertFalse(tints.contains { $0 == nil }, section.id)
            XCTAssertEqual(Set(tints.compactMap { $0 }).count, tints.count, section.id)
        }
        let playlistTints = content.sections.first { $0.id == FlaccySidebarOutline.playlists.id }?.items.compactMap { item -> MidgarColor? in
            if case .row(let row) = item.kind { row.tint } else { nil }
        }
        XCTAssertEqual(playlistTints, Array(repeating: MidgarColor(FlaccySidebarOutline.tint(of: .playlists)), count: 2))
    }

    @MainActor func testAnEndedTrialLocksTheSongAndMakeAPlaylistAndNothingElse() {
        var ended = facts(.expired, playlists: [FlaccySidebarOutline.playlist(1, named: "Mix")])
        ended.allowsPlayback = false
        XCTAssertEqual(lockedIDs(ended), [ID.nowPlaying, ID.playlistMaker])
        XCTAssertEqual(lockedIDs(facts(.trial(daysRemaining: 3))), [])
        XCTAssertEqual(lockedIDs(facts(.purchased(.lifetime))), [])
    }

    @MainActor func testFlaccyProStandsOnItsStageForEveryoneWhoHasNotBoughtIt() {
        for state in [EntitlementState.trialNotStarted, .trial(daysRemaining: 4), .expired, .secondLookReady] {
            let sections = FlaccySidebarOutline.content(facts(state)).sections.map(\.id)
            XCTAssertEqual(Array(sections.prefix(2)), [ID.places, ID.proStage], "\(state)")
        }
        var listener = facts(.trial(daysRemaining: 4))
        listener.recentAlbums = (1...7).map { FlaccySidebarOutline.Album(title: "Album \($0)", artist: "Artist") }
        guard case .premium(let stage) = FlaccySidebarOutline.content(listener).item(ID.pro)?.kind else { return XCTFail("no stage") }
        XCTAssertEqual(stage.cards.count, FlaccySidebarOutline.coversInHand)
        XCTAssertEqual(stage.cards.first?.caption, PaywallCopy.features.first?.title)
        XCTAssertTrue(stage.tours)
        guard case .premium(let bare) = FlaccySidebarOutline.content(facts(.expired)).item(ID.pro)?.kind else { return XCTFail("no stage") }
        XCTAssertFalse(bare.tours)
        var newcomer = facts(.trialNotStarted)
        newcomer.lifetime = nil
        guard case .premium(let welcome) = FlaccySidebarOutline.content(newcomer).item(ID.pro)?.kind else { return XCTFail("no stage") }
        XCTAssertNil(welcome.detail, "no price before a song of the person's own has played")
        XCTAssertEqual(welcome.body, PaywallCopy.trialStartsLine)
        for state in [EntitlementState.purchased(.yearly), .purchased(.monthly), .purchased(.lifetime)] {
            XCTAssertFalse(ids(FlaccySidebarOutline.content(facts(state))).contains(ID.pro), "\(state)")
        }
        let floor = FlaccySidebarOutline.content(facts(.purchased(.yearly))).floor
        XCTAssertEqual(floor, PaywallHeroStage.floorLook())
        XCTAssertEqual(floor?.atmosphere, .spectrum, "an owner's floor plays the song")
        XCTAssertEqual(floor?.palette.map { max($0.red, $0.green, $0.blue) }, Array(repeating: 1, count: floor?.palette.count ?? 0))
        var playing = facts(.purchased(.lifetime))
        let cover = [MidgarHeroColor(red: 0.4, green: 0.1, blue: 0.05), MidgarHeroColor(red: 0.05, green: 0.2, blue: 0.3)]
        playing.coverColours = cover
        let covered = FlaccySidebarOutline.content(playing).floor
        XCTAssertEqual(covered?.palette, cover.map(PaywallHeroStage.lit), "the floor plays the song in its cover's colours")
        XCTAssertEqual(covered?.paletteOnLight, cover, "light glass gets the cover's own deeper colours")
        XCTAssertNil(FlaccySidebarOutline.content(facts(.trialNotStarted)).floor)
        XCTAssertNil(FlaccySidebarOutline.content(listener).floor)
    }

    @MainActor func testAConnectedServerIsAStatusAndWithoutOneTheSetupIsOffered() {
        var connected = facts(.purchased(.lifetime))
        let row = FlaccyServerRowModel(status: .serverDiskFull(server: "arch"), songCount: 1_284, deviceCount: 2)
        connected.server = FlaccySidebarOutline.Server(name: "arch", status: .serverDiskFull(server: "arch"), row: row)
        connected.offersServerSetup = true
        let content = FlaccySidebarOutline.content(connected)
        guard case .status(let status) = content.item(ID.server)?.kind else { return XCTFail("no server status") }
        XCTAssertEqual(status.health, .trouble)
        XCTAssertTrue(status.isAlarming)
        XCTAssertEqual(status.tallies.count, 2)
        XCTAssertNil(content.item(ID.serverSetup))

        var unpaired = facts(.purchased(.lifetime))
        unpaired.offersServerSetup = true
        XCTAssertNotNil(FlaccySidebarOutline.content(unpaired).item(ID.serverSetup))
        XCTAssertNil(FlaccySidebarOutline.content(facts(.purchased(.lifetime))).item(ID.serverSetup))
    }

    @MainActor func testTheHeaderSaysThePlanAndTheCoverKeyReadsBack() {
        XCTAssertEqual(FlaccySidebarOutline.content(facts(.purchased(.lifetime))).header?.subtitle, String(localized: "Lifetime member"))
        let art = FlaccySidebarOutline.coverArt(album: "Kid A", artist: "Radiohead")
        XCTAssertEqual(FlaccySidebarOutline.cover(of: art)?.album, "Kid A")
        XCTAssertEqual(FlaccySidebarOutline.cover(of: art)?.artist, "Radiohead")
        XCTAssertNil(FlaccySidebarOutline.cover(of: MidgarSidebarArt("dusk")))
    }

    /// The albums played last stand as covers on a shelf under the places, the one playing marked live, each opening
    /// the album its id names; nothing played yet, no shelf.
    @MainActor func testTheAlbumsPlayedLastStandOnAShelfWithThePlayingOneLive() throws {
        var played = facts(.purchased(.lifetime))
        played.song?.isPlaying = true
        played.recentAlbums = [
            FlaccySidebarOutline.Album(title: "Kid A", artist: "Radiohead"),
            FlaccySidebarOutline.Album(title: "Blue", artist: "Joni Mitchell"),
            FlaccySidebarOutline.Album(title: "Homogenic", artist: "Björk"),
            FlaccySidebarOutline.Album(title: "Spare", artist: "Nobody"),
        ]
        let content = FlaccySidebarOutline.content(played)
        XCTAssertEqual(content.sections.map(\.id).prefix(2), [ID.places, ID.recent])
        guard case .shelf(let shelf) = content.item(ID.recent)?.kind else { return XCTFail("no shelf") }
        XCTAssertEqual(shelf.items.count, FlaccySidebarOutline.coversAcross)
        let first = try XCTUnwrap(shelf.items.first)
        XCTAssertEqual(FlaccySidebarOutline.album(of: first.id), played.recentAlbums[0])
        guard case .row(let kidA) = first.kind, case .row(let blue) = shelf.items[1].kind else { return XCTFail("not rows") }
        XCTAssertTrue(kidA.isLive)
        XCTAssertFalse(blue.isLive)
        XCTAssertEqual(kidA.art?.shape, .cover)
        XCTAssertEqual(FlaccySidebarOutline.cover(of: try XCTUnwrap(kidA.art))?.isThumbnail, true)
        guard case .lead(let lead) = content.item(ID.nowPlaying)?.kind else { return XCTFail("no lead") }
        XCTAssertTrue(lead.isLive)
        XCTAssertNil(FlaccySidebarOutline.content(facts(.purchased(.lifetime))).item(ID.recent))
    }

    @MainActor func testTheToolsStandOnTilesOfTheirOwn() {
        let content = FlaccySidebarOutline.content(facts(.purchased(.lifetime)))
        let tools = content.sections.first { $0.id == ID.more }?.items ?? []
        XCTAssertEqual(tools.map(\.id), [ID.equalizer, ID.playlistMaker, ID.wifiTransfer, ID.settings])
        for tool in tools {
            guard case .row(let row) = tool.kind else { return XCTFail("\(tool.id) is not a row") }
            XCTAssertEqual(row.symbolStyle, .tile, tool.id)
            XCTAssertNotNil(row.tint, tool.id)
        }
    }

    @MainActor private func facts(_ state: EntitlementState, playlists: [FlaccySidebarOutline.Place] = []) -> FlaccySidebarOutline.Facts {
        var facts = FlaccySidebarOutline.Facts(state: state)
        facts.playlists = playlists
        facts.makesPlaylists = true
        facts.song = FlaccySidebarOutline.Song(
            title: "Idioteque", artist: "Radiohead", elapsed: 60, duration: 300, isPlaying: false,
            art: FlaccySidebarOutline.coverArt(album: "Kid A", artist: "Radiohead")
        )
        return facts
    }

    @MainActor private func ids(_ content: MidgarSidebarContent) -> [String] {
        content.sections.flatMap { [$0.id] + $0.items.map(\.id) }
    }

    @MainActor private func lockedIDs(_ facts: FlaccySidebarOutline.Facts) -> [String] {
        FlaccySidebarOutline.content(facts).sections.flatMap(\.items).filter(\.access.isLocked).map(\.id)
    }

    private func isInOrder(_ wanted: [String], within list: [String]) -> Bool {
        var rest = list[...]
        for id in wanted {
            guard let found = rest.firstIndex(of: id) else { return false }
            rest = rest[rest.index(after: found)...]
        }
        return true
    }
}
