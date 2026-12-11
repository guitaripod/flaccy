import MidgarCore
#if DEBUG
import FlaccyCore
import UIKit

/// Opens an artist page over the device's own library and proves it without a touch: the page waits for its
/// lookups, lists its sections, switches every Top Songs view and discography shelf, opens a member's page and
/// comes back, and plays nothing. Each check logs `ArtistPageExercise PASS/FAIL`; the run ends with
/// `ARTIST PAGE EXERCISE PASSED` or `FAILED`. Launch with `--exercise-artist-page` (on a device `FLACCY_ARGS`);
/// `FLACCY_ARTIST=<name>` picks the artist (else the one with the most records), and `FLACCY_ARTIST_STEP=<seconds>`
/// then walks down the page a screen at a time for `devicectl device capture screenshot`, leaving it at the foot.
@MainActor
enum ArtistPageExercise {

    static let launchArgument = "--exercise-artist-page"

    private static var results: [Bool] = []

    static func runIfRequested(tabs: AppTabBarController) {
        guard DebugLaunch.arguments.contains(launchArgument) else { return }
        Task { await run(tabs: tabs) }
    }

    private static func run(tabs: AppTabBarController) async {
        guard await waitUntil(seconds: 60, { !Library.shared.albums.isEmpty }) else { return finish("the library never loaded") }
        try? await Task.sleep(for: .seconds(2))
        let environment = ProcessInfo.processInfo.environment
        guard let name = environment["FLACCY_ARTIST"] ?? busiestArtist() else { return finish("the library names no artist") }
        tabs.show(.library)
        let split = ArtistDetailViewController.split(name)
        let page = ArtistDetailViewController(artistName: name, albums: split.credited, appearsOn: split.appearsOn)
        tabs.libraryNavigation.pushViewController(page, animated: true)
        let opened = CACurrentMediaTime()
        check("the page settles its songs", await waitUntil(seconds: 10) { page.songs.answered })
        check("the profile lookup answers", await waitUntil(seconds: 40) { page.record != nil && page.record?.outcome != nil })
        MidgarLog.info("ArtistPageExercise \(name): profile \(page.record.map { "\($0.outcome)" } ?? "none") after \(Int((CACurrentMediaTime() - opened) * 1000)) ms, story \(page.record?.story?.language ?? "none"), members \(page.profile?.members.count ?? 0), bands \(page.profile?.memberOf.count ?? 0), links \(page.profile?.links.count ?? 0)", category: .general)
        try? await Task.sleep(for: .seconds(2))

        let sections = page.dataSource.snapshot().sectionIdentifiers
        MidgarLog.info("ArtistPageExercise sections: \(sections.map { "\($0)" }.joined(separator: ", "))", category: .general)
        check("the hero and actions lead the page", Array(sections.prefix(2)) == [.hero, .actions])
        let items = page.dataSource.snapshot().itemIdentifiers
        check("every item is listed once", Set(items).count == items.count)
        if page.listening.map({ $0.plays > 0 }) == true {
            check("a played artist has the listening card", sections.contains(.listening))
        }
        if !page.rails.isEmpty {
            check("a profile with members shows their rails", sections.contains(.rail(0)))
        }
        if page.storyText != nil {
            check("a story shows under About", sections.contains(.story))
        }

        for pick in [ArtistSongsState.Pick.mine, .popular] where page.songs.showsChips {
            page.choose(pick)
            let shown = page.dataSource.snapshot().itemIdentifiers(inSection: .songs).count
            check("Top Songs shows \(pick) with \(shown) songs", page.songs.pick == pick && shown > 0)
        }
        for shelf in page.library.shelves.reversed() {
            page.choose(shelf: shelf)
            let shown = page.dataSource.snapshot().itemIdentifiers(inSection: .discography).count
            let expected = page.albums.filter { shelf.holds(page.library.kind(of: $0)) }.count
            check("the \(shelf) shelf shows its \(expected) records", shown == expected)
        }

        if let member = page.rails.first?.members.first {
            page.openArtist(member.name, mbid: member.mbid)
            let opened = await waitUntil(seconds: 5) { (tabs.libraryNavigation.topViewController as? ArtistDetailViewController)?.artistName == member.name }
            check("a member's page opens", opened)
            if let memberPage = tabs.libraryNavigation.topViewController as? ArtistDetailViewController, opened {
                check("the member's page finds their profile", await waitUntil(seconds: 40) { memberPage.record != nil })
                MidgarLog.info("ArtistPageExercise member \(member.name): \(memberPage.profile?.kind.rawValue ?? "none"), bands \(memberPage.profile?.memberOf.map(\.name) ?? [])", category: .general)
                tabs.libraryNavigation.popViewController(animated: true)
                try? await Task.sleep(for: .seconds(1))
            }
        }

        if let step = environment["FLACCY_ARTIST_STEP"].flatMap(Double.init) {
            await walkDown(page, every: step)
        }
        finish(nil)
    }

    /// Scrolls the page a screen at a time, pausing `seconds` at each stop so a capture can be taken.
    private static func walkDown(_ page: ArtistDetailViewController, every seconds: Double) async {
        guard let collection = page.collectionView else { return }
        var stop = 0
        while true {
            let bottom = collection.contentSize.height + collection.contentInset.bottom - collection.bounds.height
            let y = min(bottom, CGFloat(stop) * collection.bounds.height * 0.82)
            collection.setContentOffset(CGPoint(x: 0, y: max(0, y)), animated: false)
            MidgarLog.info("ArtistPageExercise stop \(stop) at \(Int(y)) of \(Int(bottom))", category: .general)
            try? await Task.sleep(for: .seconds(seconds))
            if y >= bottom { break }
            stop += 1
        }
    }

    private static func busiestArtist() -> String? {
        Dictionary(grouping: Library.shared.albums, by: \.artist).max { $0.value.count < $1.value.count }?.key
    }

    private static func check(_ expectation: String, _ passed: Bool) {
        results.append(passed)
        MidgarLog.info("ArtistPageExercise \(passed ? "PASS" : "FAIL"): \(expectation)", category: .general)
    }

    private static func finish(_ failure: String?) {
        if let failure { MidgarLog.error("ArtistPageExercise FAIL: \(failure)", category: .general) }
        let passed = failure == nil && !results.contains(false)
        MidgarLog.info("ARTIST PAGE EXERCISE \(passed ? "PASSED" : "FAILED")", category: .general)
    }

    private static func waitUntil(seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return condition()
    }
}
#endif
