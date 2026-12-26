import FlaccyCore
import Foundation
import XCTest
@testable import flaccy

/// An album's badge is asked for by every cell that comes on screen, which is no moment to read the database.
nonisolated final class RepresentativeTrackTests: XCTestCase {
    private func song(_ title: String, codec: String?, bitDepth: Int?, sampleRate: Int?) -> Track {
        Track(
            fileURL: URL(fileURLWithPath: "/lib/Discovery/\(title).flac"),
            title: title, artist: "Daft Punk", albumTitle: "Discovery", albumArtist: nil,
            trackNumber: 1, duration: 320, artwork: nil, dbID: 1,
            codec: codec, bitDepth: bitDepth, sampleRate: sampleRate, channels: 2
        )
    }

    private func album(_ tracks: [Track]) -> Album {
        Album(title: "Discovery", artist: "Daft Punk", artwork: nil, tracks: tracks, year: nil, genre: nil)
    }

    @MainActor
    func testABadgeIsAnsweredFromTheAlbumWithoutReadingTheDatabase() {
        let model = LibraryViewModel(library: StandInLibrary())
        LibraryViewModel.debugInvalidateSharedMeta()
        LibraryViewModel.debugResetMetaBuildCount()

        let best = model.representativeTrack(for: album([
            song("One More Time", codec: "FLAC", bitDepth: 16, sampleRate: 44_100),
            song("Aerodynamic", codec: "FLAC", bitDepth: 24, sampleRate: 96_000),
        ]))

        XCTAssertEqual(best?.title, "Aerodynamic")
        XCTAssertEqual(LibraryViewModel.debugMetaBuildCount, 0)
        XCTAssertFalse(model.isTrackMetaWarm)
    }

    @MainActor
    func testWarmingTwiceAtOnceReadsTheLibraryOnce() async {
        let model = LibraryViewModel(library: StandInLibrary())
        LibraryViewModel.debugInvalidateSharedMeta()
        LibraryViewModel.debugResetMetaBuildCount()

        async let first: Void = model.warmTrackMeta()
        async let second: Void = model.warmTrackMeta()
        _ = await (first, second)

        XCTAssertTrue(model.isTrackMetaWarm)
        XCTAssertEqual(LibraryViewModel.debugMetaBuildCount, 1)
    }
}
