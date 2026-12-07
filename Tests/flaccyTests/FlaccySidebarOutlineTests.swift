import FlaccyCore
import MidgarUI
import XCTest
@testable import flaccy

/// The iPhone's sidebar lists every place the iPad's does, in the same order, and sells only what an ended trial
/// already locks: the song in hand and Make a Playlist, with the plan's card last and only once the trial has started.
nonisolated final class FlaccySidebarOutlineTests: XCTestCase {

    private typealias ID = FlaccySidebarOutline.Identifier

    @MainActor func testThePhoneListsEveryPlaceThePadListsInTheSameOrder() {
        let tabs = AppTabBarController()
        let pad = PadSidebar(tabs: tabs)
        let playlists = [FlaccySidebarOutline.playlist(7, named: "Road"), FlaccySidebarOutline.playlist(9, named: "Rain")]
        let padGroups = [pad.libraryGroup, pad.playlistsGroup, pad.discoverGroup].flatMap { group in
            [group.identifier] + (group === pad.playlistsGroup ? playlists.map(\.id) : group.children.map(\.identifier))
        }
        let phoneTabs = [AppTabBarController.Destination.home, .recap].map(\.rawValue)
        XCTAssertEqual(tabs.tabs.prefix(3).map(\.identifier), [phoneTabs[0], pad.libraryGroup.identifier, phoneTabs[1]])

        let phone = ids(FlaccySidebarOutline.content(facts(.trial(daysRemaining: 5), playlists: playlists)))
        XCTAssertTrue(isInOrder(phoneTabs + [FlaccySidebarOutline.search.id] + padGroups, within: phone), "\(phone)")
        XCTAssertEqual(PadSidebar.Identifier.playlist(7), playlists[0].id)
        XCTAssertEqual(pad.libraryGroup.children.map(\.title), FlaccySidebarOutline.pivots.map(\.title))
        XCTAssertEqual(Set(phone).count, phone.count)
    }

    @MainActor func testAnEndedTrialLocksTheSongAndMakeAPlaylistAndNothingElse() {
        var ended = facts(.expired, playlists: [FlaccySidebarOutline.playlist(1, named: "Mix")])
        ended.allowsPlayback = false
        XCTAssertEqual(lockedIDs(ended), [ID.nowPlaying, ID.playlistMaker])
        XCTAssertEqual(lockedIDs(facts(.trial(daysRemaining: 3))), [])
        XCTAssertEqual(lockedIDs(facts(.purchased(.lifetime))), [])
    }

    @MainActor func testThePlansCardIsLastAndOnlyForATrialThatStartedAndWasNotBought() {
        for state in [EntitlementState.trial(daysRemaining: 4), .expired, .secondLookReady] {
            XCTAssertEqual(ids(FlaccySidebarOutline.content(facts(state))).last, ID.pro, "\(state)")
        }
        for state in [EntitlementState.trialNotStarted, .purchased(.yearly), .purchased(.lifetime)] {
            XCTAssertFalse(ids(FlaccySidebarOutline.content(facts(state))).contains(ID.pro), "\(state)")
        }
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
