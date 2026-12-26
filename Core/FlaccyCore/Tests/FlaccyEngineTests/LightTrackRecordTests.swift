import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

/// A light row is read by the place of its columns, so a column added to one list and not to the other would put a value
/// in the wrong field.
final class LightTrackRecordTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-light-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    func testALightRowHoldsWhatTheWholeRowHolds() throws {
        try db.insertTracks([
            TrackRecord(
                fileURL: "remote://home/42", title: "Full", artist: "Singer", albumTitle: "Album (Disc 2)",
                albumArtist: "Band", trackNumber: 7, discNumber: 3, duration: 211.5,
                dateAdded: Date(timeIntervalSince1970: 1_700_000_000), lastPlayed: Date(timeIntervalSince1970: 1_750_000_000),
                playCount: 12, aiAnalyzed: true, codec: "FLAC", bitDepth: 24, sampleRate: 96_000, channels: 2,
                loved: true, fileModifiedMs: 1_700_000_123_456, revision: 5,
                revisedAt: Date(timeIntervalSince1970: 1_760_000_000), remoteServer: "home",
                tagged: SongDetails(year: "1997", genre: "Jazz")
            ),
            TrackRecord(
                fileURL: "Bare/1.mp3", title: "Bare", artist: "Nobody", albumTitle: "", trackNumber: 0, duration: 1,
                dateAdded: Date(timeIntervalSince1970: 1_600_000_000), playCount: 0, aiAnalyzed: false
            ),
        ])

        let whole = try db.fetchAllTracks().sorted { $0.fileURL < $1.fileURL }
        let light = try db.fetchAllTracksLightweight().sorted { $0.fileURL < $1.fileURL }

        XCTAssertEqual(light.count, 2)
        for (light, whole) in zip(light, whole) {
            XCTAssertEqual(light.id, whole.id)
            XCTAssertEqual(light.fileURL, whole.fileURL)
            XCTAssertEqual(light.title, whole.title)
            XCTAssertEqual(light.artist, whole.artist)
            XCTAssertEqual(light.albumTitle, whole.albumTitle)
            XCTAssertEqual(light.albumArtist, whole.albumArtist)
            XCTAssertEqual(light.trackNumber, whole.trackNumber)
            XCTAssertEqual(light.duration, whole.duration)
            XCTAssertEqual(light.dateAdded, whole.dateAdded)
            XCTAssertEqual(light.lastPlayed, whole.lastPlayed)
            XCTAssertEqual(light.playCount, whole.playCount)
            XCTAssertEqual(light.loved, whole.loved)
            XCTAssertEqual(light.codec, whole.codec)
            XCTAssertEqual(light.bitDepth, whole.bitDepth)
            XCTAssertEqual(light.sampleRate, whole.sampleRate)
            XCTAssertEqual(light.channels, whole.channels)
            XCTAssertEqual(light.fileModifiedMs, whole.fileModifiedMs)
            XCTAssertEqual(light.revision, whole.revision)
            XCTAssertEqual(light.revisedAt, whole.revisedAt)
            XCTAssertEqual(light.taggedYear, whole.taggedYear)
            XCTAssertEqual(light.taggedGenre, whole.taggedGenre)
        }
        XCTAssertEqual(light.last?.discNumber, 3)
        XCTAssertNil(light.first?.discNumber)
    }
}
