import FlaccyCore
import FlaccyEngine
import XCTest
@testable import flaccy

nonisolated final class HomeRecentlyAddedTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-home-added-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testAnAlbumAddedOnTheServerIsNewInTheLibrary() throws {
        let manager = try makeManager()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try manager.applyRemoteCatalog(RemoteCatalogChange(
            serverID: "srv",
            inserts: [
                (songID: "old", facts: facts(album: "Old Record", created: now.addingTimeInterval(-400 * 86_400))),
                (songID: "new", facts: facts(album: "Brand New", created: now.addingTimeInterval(-2 * 86_400))),
            ],
            updates: [], newVersions: [], removedSongIDs: [], now: now
        ))
        try manager.insertTracks([localRow("Gone Quiet/1.flac", album: "Gone Quiet", added: now.addingTimeInterval(-40 * 86_400))])

        let built = try homeFeed(in: manager, now: now)

        XCTAssertEqual(
            built.recentlyAdded.map(\.title), ["Brand New", "Gone Quiet", "Old Record"],
            "the newest album to enter the library leads, whichever device holds it"
        )
        XCTAssertTrue(built.blocks.contains(.single(.recentlyAdded)))
    }

    func testAnAlbumOnTheServerOutranksThisDevicesOwnNewAlbumWhenItIsNewer() throws {
        let manager = try makeManager()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try manager.applyRemoteCatalog(RemoteCatalogChange(
            serverID: "srv",
            inserts: [(songID: "s1", facts: facts(album: "Just Landed", created: now.addingTimeInterval(-86_400)))],
            updates: [], newVersions: [], removedSongIDs: [], now: now
        ))
        try manager.insertTracks([localRow("Here Already/1.flac", album: "Here Already", added: now.addingTimeInterval(-5 * 86_400))])

        let built = try homeFeed(in: manager, now: now)

        XCTAssertEqual(built.recentlyAdded.map(\.title), ["Just Landed", "Here Already"])
    }

    private func homeFeed(in manager: DatabaseManager, now: Date) throws -> HomeFeed {
        let records = try manager.fetchAllTracks()
        let tracks = records.map { Track.from(record: $0, artwork: nil) }
        var grouped: [String: [Track]] = [:]
        for track in tracks {
            grouped["\(track.albumTitle)|\(track.credit)", default: []].append(track)
        }
        let albums = grouped.compactMap { key, albumTracks -> Album? in
            guard let first = albumTracks.first else { return nil }
            return Album(
                title: first.albumTitle, artist: first.credit, artwork: nil, tracks: albumTracks, year: nil, genre: nil
            )
        }
        let inputs = HomeFeedInputs(
            albums: albums,
            tracks: tracks,
            roster: ArtistRoster(credits: tracks.map(\.artist)),
            isPlaying: false,
            queue: [],
            currentIndex: 0,
            context: PlaybackContext(kind: .queue, id: "", title: "", subtitle: ""),
            resumePoint: nil,
            recents: [],
            dismissed: [:],
            layout: .standard,
            promo: HomePromoInputs(
                phase: .purchased, entitlementsLoaded: true, welcomeBackOpen: false,
                playsAreScrobbled: false, ownTrackCount: 0
            ),
            now: now,
            calendar: Calendar(identifier: .gregorian)
        )
        return HomeFeedBuilder.build(inputs, database: manager)
    }

    private func makeManager() throws -> DatabaseManager {
        try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    private func facts(album: String, created: Date) -> RemoteSongFacts {
        RemoteSongFacts(
            title: "Song", artist: "Artist", albumTitle: album, albumArtist: nil, trackNumber: 1, duration: 20,
            suffix: "flac", size: 1_000, coverArt: nil, albumId: nil, codec: "FLAC", bitDepth: 16, sampleRate: 44_100,
            channels: 2, fingerprint: nil, created: created
        )
    }

    private func localRow(_ path: String, album: String, added: Date) -> TrackRecord {
        TrackRecord(
            fileURL: path, title: "Song", artist: "Artist", albumTitle: album, trackNumber: 1, duration: 100,
            dateAdded: added, playCount: 0, aiAnalyzed: true
        )
    }
}
