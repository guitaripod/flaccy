import FlaccyCore
import XCTest
@testable import flaccy

/// How what a lookup brought reaches the screens.
nonisolated final class EnrichmentRefreshTests: XCTestCase {

    @MainActor func testACoverIsShownAtOnceAndOnceMoreWhenTheLibraryWasReadAgain() async {
        let screens = Screens()
        let refresh = screens.refresh()

        refresh.note(outcome(gained: [.cover, .year]), of: .album(title: "Discovery", artist: "Daft Punk"))
        XCTAssertEqual(screens.seen, ["Discovery"])

        refresh.passEnded()
        await screens.settle()
        XCTAssertEqual(screens.seen, ["Discovery", "library", "Discovery"])
    }

    @MainActor func testAPassThatFoundAGenreAndTwoNamesReadsTheLibraryOnce() async {
        let screens = Screens()
        let refresh = screens.refresh()

        refresh.note(outcome(gained: [.genre]), of: .album(title: "Discovery", artist: "Daft Punk"))
        refresh.note(outcome(gained: [.identified]), of: .aiBatch(directory: "A", tracks: []))
        refresh.note(outcome(gained: [.identified]), of: .aiBatch(directory: "B", tracks: []))
        refresh.passEnded()
        await screens.settle()

        XCTAssertEqual(screens.seen, ["library"])
    }

    @MainActor func testWhatTheLibraryDoesNotShowReadsNothingAgain() async {
        let screens = Screens()
        let refresh = screens.refresh()

        refresh.note(outcome(gained: [.artistBio, .artistImage]), of: .artist(name: "Daft Punk"))
        refresh.note(outcome(gained: []), of: .album(title: "Discovery", artist: "Daft Punk"))
        refresh.note(outcome(gained: [.mbid]), of: .album(title: "Homework", artist: "Daft Punk"))
        refresh.passEnded()
        await screens.settle()

        XCTAssertEqual(screens.seen, [])
    }

    @MainActor func testALibraryBeingScannedIsNotReadHalfway() async {
        let screens = Screens()
        screens.isScanning = true
        let refresh = screens.refresh()

        refresh.note(outcome(gained: [.year]), of: .album(title: "Discovery", artist: "Daft Punk"))
        refresh.passEnded()
        await screens.settle()

        XCTAssertEqual(screens.seen, [])
    }

    private func outcome(gained: EnrichmentFields) -> EnrichmentTaskOutcome {
        EnrichmentTaskOutcome(
            scope: .album, key: "", title: nil, resolved: gained, gained: gained, failure: nil, status: .satisfied,
            interruption: nil, attempted: true
        )
    }
}

/// What was asked of the screens, in order.
@MainActor private final class Screens {
    var isScanning = false
    private(set) var seen: [String] = []

    func refresh() -> EnrichmentRefresh {
        EnrichmentRefresh(
            isScanning: { self.isScanning },
            reload: { self.seen.append("library") },
            announceCovers: { self.seen += $0.map(\.title) }
        )
    }

    /// Longer than a refresh waits after the end of a pass, so a second one would show.
    func settle() async {
        try? await Task.sleep(for: .seconds(EnrichmentPolicy.refreshAfterPass * 1.5))
    }
}
