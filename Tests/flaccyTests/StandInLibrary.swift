import FlaccyCore
import Foundation
@testable import flaccy

/// A library that holds what a test puts in it and reads nothing. Its songs are left out of `allTracks`, which keeps the
/// test host's own record of its first library as it was.
final class StandInLibrary: LibraryProviding {
    var albums: [Album] = []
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
