import FlaccyCore
import XCTest
@testable import flaccy

/// The Debut stands over the app only while there is nothing to browse. It used to stay on hand for the rest of that
/// first launch without ever ending, and everything that politely waited for it, a tap on See Plans and the question about
/// trial reminders among it, waited for good.
nonisolated final class FirstRunTests: XCTestCase {

    @MainActor
    func testAFirstRunThatSteppedAsideGoesOnToItsEnd() {
        let library = StandInLibrary()
        let model = firstLaunch(over: library)
        XCTAssertEqual(model.routedState().surface, .debut)
        XCTAssertEqual(model.debutAct, .indexing)

        library.fill()
        model.latestLoad = .idle
        report(.running, remaining: 19, to: model)
        XCTAssertEqual(model.routedState().surface, .ambient)
        XCTAssertEqual(model.debutAct, .finishing)

        report(.running, remaining: 0, to: model)
        _ = model.routedState()
        XCTAssertEqual(model.debutAct, .finishing, "one kind of lookup is done, the next has not begun")

        report(.idle, remaining: 0, to: model)
        _ = model.routedState()
        XCTAssertEqual(model.debutAct, .summary)
    }

    @MainActor
    func testAFirstRunHoldsNothingBackOnceThereIsALibraryAndThenEnds() async throws {
        let library = StandInLibrary()
        let model = firstLaunch(over: library)
        let screen = try firstLaunchScreen(showing: model)
        XCTAssertTrue(screen.debutOwnsScreen)

        library.fill()
        model.latestLoad = .idle
        report(.running, remaining: 19, to: model)
        let left = expectation(forNotification: LibraryViewController.debutDidLeaveScreen, object: screen)
        screen.render(loadState: model.routedState(), animated: false)
        await fulfillment(of: [left], timeout: 2)
        XCTAssertFalse(screen.debutOwnsScreen, "a paywall or a question asked for now comes up now")
        XCTAssertTrue(screen.debutWaitsBehindItsLine, "the line still opens the wall while covers arrive")

        report(.idle, remaining: 0, to: model)
        screen.render(loadState: model.routedState(), animated: false)
        for _ in 0..<100 where screen.debutView != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(screen.debutView)
        XCTAssertFalse(screen.debutWaitsBehindItsLine, "the line opens the report of what was looked up")
    }

    @MainActor
    func testAnEmptyFirstLaunchLetsGoOfTheFirstRun() throws {
        let model = firstLaunch(over: StandInLibrary())
        let screen = try firstLaunchScreen(showing: model)
        XCTAssertTrue(screen.debutOwnsScreen)

        model.latestLoad = .idle
        screen.render(loadState: model.routedState(), animated: false)
        XCTAssertNil(screen.debutView)
        XCTAssertFalse(screen.debutOwnsScreen)
        XCTAssertFalse(model.debutIsPending)
        XCTAssertFalse(model.debutCompleted, "the music this is the first run of has yet to come")
    }

    /// Most people open Flaccy before it holds a song and copy their music over while it is open.
    @MainActor
    func testSongsThatCameToAnOpenAppAreToldOnTheLineAndTheirFirstRunEnds() async throws {
        let library = StandInLibrary()
        let model = firstLaunch(over: library)
        let screen = try firstLaunchScreen(showing: model)
        model.latestLoad = .idle
        screen.render(loadState: model.routedState(), animated: false)

        model.latestLoad = LibraryLoadProgress(phase: .findingFiles)
        screen.render(loadState: model.routedState(), animated: false)
        XCTAssertFalse(screen.showsStatusLine, "a look at a folder that is still empty says nothing")
        XCTAssertNil(screen.debutView)

        model.latestLoad = LibraryLoadProgress(phase: .readingTags, completed: 1, total: 2, filesFound: 2)
        screen.render(loadState: model.routedState(), animated: false)
        XCTAssertTrue(screen.showsStatusLine)
        XCTAssertFalse(screen.debutOwnsScreen, "no wall comes up over an app in use")
        XCTAssertTrue(screen.debutWaitsBehindItsLine)

        library.fill()
        model.latestLoad = .idle
        screen.render(loadState: model.routedState(), animated: false)
        XCTAssertEqual(model.debutAct, .finishing)
        XCTAssertTrue(screen.showsStatusLine, "the page would jump up and down again before the first lookup")

        report(.running, remaining: 19, to: model)
        screen.render(loadState: model.routedState(), animated: false)
        XCTAssertTrue(screen.showsStatusLine)
        report(.idle, remaining: 0, to: model)
        screen.render(loadState: model.routedState(), animated: false)
        for _ in 0..<100 where screen.debutView != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(screen.debutView)
        XCTAssertTrue(model.debutCompleted)
        screen.render(loadState: model.routedState(), animated: false)
        XCTAssertFalse(screen.showsStatusLine)
    }

    @MainActor
    func testWhatTheLookupsSaidBeforeTheScanWasOverDoesNotEndTheFirstRun() {
        let library = StandInLibrary()
        let model = firstLaunch(over: library)
        report(.idle, remaining: 0, to: model)
        _ = model.routedState()

        library.fill()
        model.latestLoad = .idle
        _ = model.routedState()
        _ = model.routedState()
        XCTAssertEqual(model.debutAct, .finishing, "nothing has been looked up for these songs yet")
    }

    /// Beside a thousand albums lie a thousand pictures, and the lookups wait until they are read.
    @MainActor
    func testTheFirstRunWaitsForTheCoversBesideTheSongs() async throws {
        let library = StandInLibrary()
        let model = firstLaunch(over: library)
        _ = model.routedState()
        library.fill()
        library.isReadingCovers = true
        model.latestLoad = .idle
        _ = model.routedState()
        report(.idle, remaining: 0, to: model)
        _ = model.routedState()
        XCTAssertEqual(model.debutAct, .finishing, "that was the pass before")

        library.isReadingCovers = false
        _ = model.routedState()
        XCTAssertEqual(model.debutAct, .finishing, "the job has yet to count what is due")
        report(.running, remaining: 3, to: model)
        _ = model.routedState()
        XCTAssertEqual(model.debutAct, .finishing)
        report(.idle, remaining: 0, to: model)
        _ = model.routedState()
        XCTAssertEqual(model.debutAct, .summary)
    }

    /// A library takes minutes over a cable, and its first songs are listed while the last are still on their way.
    @MainActor
    func testTheFirstRunWaitsForTheSongsStillBeingCopiedIn() {
        let library = StandInLibrary()
        let model = firstLaunch(over: library)
        _ = model.routedState()
        library.fill()
        library.isReceivingSongs = true
        model.latestLoad = .idle
        _ = model.routedState()
        XCTAssertNotEqual(model.routedState().surface, .debut, "what is here can be played")
        XCTAssertEqual(model.debutAct, .finishing)
        XCTAssertNil(model.finishingStartedAt, "the curtain does not fall before the last song is here")
        report(.idle, remaining: 0, to: model)
        _ = model.routedState()
        XCTAssertEqual(model.debutAct, .finishing, "the card counts the whole library")

        library.isReceivingSongs = false
        _ = model.routedState()
        XCTAssertNotNil(model.finishingStartedAt)
        report(.running, remaining: 3, to: model)
        _ = model.routedState()
        XCTAssertEqual(model.debutAct, .finishing)
        report(.idle, remaining: 0, to: model)
        _ = model.routedState()
        XCTAssertEqual(model.debutAct, .summary)
    }

    /// A server that is added asks for the state again, with no scan behind it to end what it would begin.
    @MainActor
    func testAnEmptyLibraryThatHasBeenReadIsNotOpening() {
        let library = StandInLibrary()
        library.loadProgress = .idle
        let model = LibraryViewModel(library: library)
        model.debutCompleted = false
        XCTAssertEqual(model.currentLoadState.surface, .debut)

        model.latestLoad = .idle
        _ = model.routedState()
        library.hasSettledFirstLoad = true
        XCTAssertNotEqual(model.currentLoadState.surface, .debut)
        XCTAssertFalse(model.debutIsPending)
    }

    @MainActor
    func testTheCardCountsOneAsOneAndKeepsItsThousandsApart() {
        XCTAssertEqual(LibraryDebutCopy.coversLine(coversResolved: 1, albumsDated: 1), "1 cover found · 1 album dated".dotsKept)
        XCTAssertEqual(LibraryDebutCopy.coversLine(coversResolved: 1_191, albumsDated: 0), "1,191 covers found · 0 albums dated".dotsKept)
        XCTAssertEqual(LibraryDebutCopy.aiLine(cleanedTracks: 1), "1 track cleaned up by Flaccy AI")
        XCTAssertEqual(LibraryDebutCopy.aiLine(cleanedTracks: 1_402), "1,402 tracks cleaned up by Flaccy AI")
    }

    @MainActor
    func testTheLineSettingsKeepsLeavesOutACleanupThatNeverRan() {
        let built = Date(timeIntervalSince1970: 1_797_940_800)
        let day = LibraryLoadPhaseCopy.day(built)
        XCTAssertEqual(
            LibraryDebutCopy.settingsSummary(builtOn: built, trackCount: 1_402, aiCleanedTracks: 0),
            "Library built \(day) · 1,402 tracks".dotsKept
        )
        XCTAssertEqual(
            LibraryDebutCopy.settingsSummary(builtOn: built, trackCount: 1, aiCleanedTracks: 1),
            "Library built \(day) · 1 track · 1 cleaned up by AI".dotsKept
        )
    }

    @MainActor
    func testALibraryIsAsLongAsItsTwoLargestUnits() {
        let lengths: [(Double, String)] = [
            (.nan, "0 seconds"), (-5, "0 seconds"), (59.9, "59 seconds"), (60, "1 minute"), (43 * 60 + 59, "43 minutes"),
            (3_600, "1 hour"), (5_400, "1 hour, 30 minutes"), (86_399, "23 hours, 59 minutes"), (2 * 86_400, "2 days"),
            (90_000, "1 day, 1 hour"),
        ]
        for (seconds, words) in lengths {
            XCTAssertEqual(LibraryDebutCopy.duration(seconds), words)
        }
    }

    @MainActor
    private func firstLaunch(over library: StandInLibrary) -> LibraryViewModel {
        let model = LibraryViewModel(library: library)
        model.debutCompleted = false
        model.latestLoad = LibraryLoadProgress(phase: .readingTags, completed: 1, total: 2)
        return model
    }

    /// The Library screen as a phone that never held any music opens it.
    @MainActor
    private func firstLaunchScreen(showing model: LibraryViewModel) throws -> LibraryViewController {
        let hadLibrary = LibraryStartupProbe.hadIndexedLibrary
        LibraryStartupProbe.clear()
        defer { if hadLibrary { LibraryStartupProbe.markIndexed() } }
        let screen = LibraryViewController(viewModel: model)
        screen.loadViewIfNeeded()
        XCTAssertNotNil(screen.debutView)
        return screen
    }

    @MainActor
    private func report(_ activity: EnrichmentJobProgress.Activity, remaining: Int, to model: LibraryViewModel) {
        model.jobWatch.jobReported()
        model.latestJob = EnrichmentJobProgress(
            activity: activity, scope: .album, remaining: remaining, completedThisRun: 1, exhausted: 0,
            currentTitle: nil, startedAt: Date(timeIntervalSinceNow: -5)
        )
    }
}

private extension LibraryViewController {
    var showsStatusLine: Bool { statusBannerHeight.constant > 0 }
}

/// A library that holds what a test puts in it and reads nothing. Its songs are left out of `allTracks`, which keeps the
/// test host's own record of its first library as it was.
private final class StandInLibrary: LibraryProviding {
    private(set) var albums: [Album] = []
    let allTracks: [Track] = []
    let artistRoster = ArtistRoster(credits: [])
    let isLoading = false
    let isScanning = false
    var isReadingCovers = false
    var isReceivingSongs = false
    let isRestoringIndexedLibrary = false
    var hasSettledFirstLoad = false
    let isListingPartial = false
    var loadProgress = LibraryLoadProgress(phase: .openingLibrary)
    let loadFraction = 0.0
    let isImporting = false

    func fill() {
        let song = Track(
            fileURL: URL(fileURLWithPath: "/lib/Discovery/01 One More Time.flac"),
            title: "One More Time", artist: "Daft Punk", albumTitle: "Discovery", albumArtist: nil,
            trackNumber: 1, duration: 320, artwork: nil, dbID: 1,
            codec: "FLAC", bitDepth: 16, sampleRate: 44_100, channels: 2
        )
        albums = [Album(title: "Discovery", artist: "Daft Punk", artwork: nil, tracks: [song], year: nil, genre: nil)]
    }

    func reload(leavingFreshFiles: Bool) async {}
    func resetAndReload() async {}
    func reloadFromDatabase() async {}
    func deleteTracks(_ tracks: [Track]) async {}
    func settleRevisions() async {}
    func settleDiskReading() async -> Bool { true }
    func version(of track: Track) -> TrackVersion? { nil }
    func withReloadsHeld<T: Sendable>(_ work: () async -> T) async -> T { await work() }

    func importFiles(
        from urls: [URL],
        progress: @escaping @MainActor @Sendable (LibraryImportProgress) -> Void,
        decideReplacements: @escaping ImportReplacementDecider
    ) async -> LibraryImportOutcome { .empty }

    func debutSummary() async -> LibraryDebutSummary {
        LibraryDebutSummary(
            trackCount: 1, albumCount: 1, artistCount: 1, coversResolved: 1, albumsDated: 1, aiCleanedTracks: 0,
            losslessTrackCount: 1, averageBitrate: 1_411, totalDurationSeconds: 320, completedAt: Date()
        )
    }
}
