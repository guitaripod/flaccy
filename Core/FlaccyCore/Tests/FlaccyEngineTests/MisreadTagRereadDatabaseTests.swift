import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

/// The one-time pass that sends misread tags back to their files: which songs lose their signature and which keep it.
final class MisreadTagRereadDatabaseTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-misread-tags-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    /// The text as GBK bytes read as Latin-1, the way a library indexed before the repair stored it.
    private func misread(_ text: String) throws -> String {
        let gbk = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let data = try XCTUnwrap(text.data(using: gbk))
        return String(String.UnicodeScalarView(data.map { Unicode.Scalar($0) }))
    }

    private func insert(
        _ path: String, title: String, artist: String, album: String, remoteServer: String? = nil, analyzed: Bool = false
    ) throws {
        var record = TrackRecord(
            fileURL: path, title: title, artist: artist, albumTitle: album, trackNumber: 1,
            duration: 200, dateAdded: Date(), playCount: 0, aiAnalyzed: analyzed, codec: "MP3"
        )
        record.remoteServer = remoteServer
        record.fileSize = 4_096
        record.fileModifiedMs = 1_700_000_000_000
        record.audioFingerprint = "fingerprint"
        try db.insertTrack(record)
    }

    private func isSigned(_ path: String) throws -> Bool {
        let version = try XCTUnwrap(try db.fetchStoredVersion(relativePath: path))
        XCTAssertEqual(version.fingerprint, "fingerprint")
        return version.signature != nil
    }

    func testOnlyLocalSongsWithMisreadTagsAreSentBackToTheirFiles() throws {
        try insert("jay/qilixiang.mp3", title: try misread("七里香"), artist: try misread("周杰伦"), album: try misread("七里香"))
        try insert("crue/girls.mp3", title: "Girls, Girls, Girls", artist: "Mötley Crüe", album: "Décadence")
        try insert("jay/proper.flac", title: "七里香", artist: "周杰伦", album: "七里香")
        try insert("journey/dont.mp3", title: "Don\u{92}t Stop Believin\u{92}", artist: "Journey", album: "Escape")
        try insert("remote://server/song", title: try misread("七里香"), artist: try misread("周杰伦"), album: "x", remoteServer: "server")

        try db.dbQueue.write { try MisreadTagReread.run($0) }

        XCTAssertFalse(try isSigned("jay/qilixiang.mp3"))
        XCTAssertFalse(try isSigned("journey/dont.mp3"))
        XCTAssertTrue(try isSigned("crue/girls.mp3"))
        XCTAssertTrue(try isSigned("jay/proper.flac"))
        XCTAssertTrue(try isSigned("remote://server/song"))
    }

    func testASongSentBackIsTakenForARetaggedFile() throws {
        try insert("jay/qilixiang.mp3", title: try misread("七里香"), artist: try misread("周杰伦"), album: try misread("七里香"))
        try db.dbQueue.write { try MisreadTagReread.run($0) }

        let stored = try XCTUnwrap(try db.fetchStoredVersion(relativePath: "jay/qilixiang.mp3"))
        let current = FileSignature(size: 4_096, modifiedMilliseconds: 1_700_000_000_000)
        XCTAssertTrue(TrackRevision.needsInspection(stored: stored, current: current))
        XCTAssertEqual(TrackRevision.classify(stored: stored, currentFingerprint: "fingerprint"), .retagged)
    }

    func testAnAnalyzedSongStillMisreadTakesItsNamesFromTheFileAgain() throws {
        let path = "jay/qilixiang.mp3"
        try insert(path, title: try misread("七里香"), artist: try misread("周杰伦"), album: try misread("七里香"), analyzed: true)
        try insert("crue/girls.mp3", title: "Girls, Girls, Girls", artist: "Mötley Crüe", album: "Décadence", analyzed: true)
        try db.dbQueue.write { try MisreadTagReread.run($0) }

        let reread = TrackMetadataRefresh(
            title: "七里香", artist: "周杰伦", albumTitle: "七里香", albumArtist: "周杰伦", trackNumber: 1, duration: 200,
            artworkData: nil, codec: "MP3", bitDepth: nil, sampleRate: 44_100, channels: 2)
        XCTAssertTrue(try db.refreshMetadata(relativePath: path, with: reread))

        let tracks = Dictionary(uniqueKeysWithValues: try db.fetchAllTracks().map { ($0.fileURL, $0) })
        XCTAssertEqual(tracks[path]?.title, "七里香")
        XCTAssertEqual(tracks[path]?.artist, "周杰伦")
        XCTAssertEqual(tracks[path]?.albumTitle, "七里香")
        XCTAssertEqual(tracks[path]?.aiAnalyzed, false)
        XCTAssertEqual(tracks["crue/girls.mp3"]?.aiAnalyzed, true)
    }
}
