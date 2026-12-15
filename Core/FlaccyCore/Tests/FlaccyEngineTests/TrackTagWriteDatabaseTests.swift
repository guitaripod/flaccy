import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

/// Get Info tag writes over real database rows and FLAC files: a save writes changed fields into the file, a revert
/// puts the original values back, remote and non-FLAC songs are skipped, and a file that cannot be rewritten is
/// reported while the database edit stands. Mirrors the tests in `linux/library/src/tag_write.rs`.
final class TrackTagWriteDatabaseTests: XCTestCase {

    private let streamInfo: [UInt8] = (0..<34).map { UInt8($0) }
    private let padding: [UInt8] = [0, 0, 0, 0]
    private let audio: [UInt8] = [0xFF, 0xF8, 0x69, 0x18, 0x00, 0x00, 0xDE, 0xAD, 0xBE, 0xEF, 0x80, 0x7F, 0x00]
    private var directory: URL!
    private var libraryRoot: URL!
    private var db: DatabaseManager!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-tag-write-\(UUID().uuidString)", isDirectory: true)
        libraryRoot = directory.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: libraryRoot, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        unlock(directory)
        try? FileManager.default.removeItem(at: directory)
    }

    private func unlock(_ url: URL) {
        let manager = FileManager.default
        if let enumerator = manager.enumerator(at: url, includingPropertiesForKeys: nil) {
            for case let child as URL in enumerator {
                try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: child.path)
            }
        }
        try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    private func block(type: UInt8, payload: [UInt8], last: Bool) -> [UInt8] {
        [
            (last ? 0x80 : 0) | type,
            UInt8((payload.count >> 16) & 0xFF),
            UInt8((payload.count >> 8) & 0xFF),
            UInt8(payload.count & 0xFF),
        ] + payload
    }

    private func le32(_ value: UInt32) -> [UInt8] {
        [
            UInt8(value & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 24) & 0xFF),
        ]
    }

    private func vorbisComment(vendor: String, comments: [String]) -> [UInt8] {
        var payload = le32(UInt32(vendor.utf8.count)) + Array(vendor.utf8) + le32(UInt32(comments.count))
        for comment in comments {
            payload += le32(UInt32(comment.utf8.count)) + Array(comment.utf8)
        }
        return payload
    }

    private func flac(comments: [String]) -> Data {
        var bytes = Array("fLaC".utf8)
        bytes += block(type: 0, payload: streamInfo, last: false)
        bytes += block(type: 4, payload: vorbisComment(vendor: "Flaccy Test", comments: comments), last: false)
        bytes += block(type: 1, payload: padding, last: true)
        bytes += audio
        return Data(bytes)
    }

    @discardableResult
    private func writeFile(_ relativePath: String, data: Data) throws -> URL {
        let url = libraryRoot.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    @discardableResult
    private func insert(
        _ path: String, title: String, artist: String = "Artist", album: String = "Album",
        albumArtist: String? = nil, number: Int = 1, disc: Int? = nil, codec: String? = "FLAC"
    ) throws -> Int64 {
        try XCTUnwrap(db.insertTrack(TrackRecord(
            fileURL: path, title: title, artist: artist, albumTitle: album, albumArtist: albumArtist,
            trackNumber: number, discNumber: disc, duration: 200, dateAdded: Date(), playCount: 0,
            aiAnalyzed: false, codec: codec
        )).id)
    }

    func testSaveWritesChangedFieldsIntoTheFlacFileAndKeepsEverythingElse() throws {
        let path = "Album/01 Song.flac"
        let url = try writeFile(path, data: flac(comments: [
            "TITLE=Old Title", "ARTIST=Old Artist", "ALBUM=Album", "TRACKNUMBER=1", "X-CUSTOM=Keep=Me",
        ]))
        let id = try insert(path, title: "Old Title", artist: "Old Artist", album: "Album", number: 1)
        let snapshots = try db.trackInfo(trackIDs: [id])
        let edit = TrackInfoEdit(fields: [.title, .artist, .trackNumber], values: TrackInfoValues(
            title: "New Title", artist: "New Artist", albumTitle: "Album", albumArtist: nil, trackNumber: 7, discNumber: nil
        ))
        try db.editTrackInfo(trackIDs: [id], edit: edit)
        let failures = TrackTagWriter.applySave(
            snapshots: snapshots, edit: edit, year: nil, genre: nil, libraryRoot: libraryRoot
        )

        XCTAssertEqual(failures, [])
        let data = try Data(contentsOf: url)
        let comments = FlacTag.comments(in: data)
        XCTAssertEqual(comments["TITLE"], ["New Title"])
        XCTAssertEqual(comments["ARTIST"], ["New Artist"])
        XCTAssertEqual(comments["TRACKNUMBER"], ["7"])
        XCTAssertEqual(comments["ALBUM"], ["Album"])
        XCTAssertEqual(comments["X-CUSTOM"], ["Keep=Me"])
        XCTAssertEqual(Array(data.suffix(audio.count)), audio)
    }

    func testSaveWritesAndClearsDateAndGenreForTheAlbum() throws {
        let path = "Album/01 Song.flac"
        let url = try writeFile(path, data: flac(comments: [
            "TITLE=Song", "DATE=2001", "GENRE=Rock", "X-CUSTOM=Keep",
        ]))
        let id = try insert(path, title: "Song")
        let snapshots = try db.trackInfo(trackIDs: [id])
        let empty = TrackInfoEdit(fields: [], values: TrackInfoValues(
            title: "", artist: "", albumTitle: "", albumArtist: nil, trackNumber: 0, discNumber: nil
        ))
        let set = TrackTagWriter.applySave(
            snapshots: snapshots, edit: empty, year: .some("1999"), genre: .some("Jazz"), libraryRoot: libraryRoot
        )
        XCTAssertEqual(set, [])
        var comments = FlacTag.comments(in: try Data(contentsOf: url))
        XCTAssertEqual(comments["DATE"], ["1999"])
        XCTAssertEqual(comments["GENRE"], ["Jazz"])
        XCTAssertEqual(comments["TITLE"], ["Song"])
        XCTAssertEqual(comments["X-CUSTOM"], ["Keep"])

        let clear = TrackTagWriter.applySave(
            snapshots: snapshots, edit: empty, year: .some(nil), genre: .some(nil), libraryRoot: libraryRoot
        )
        XCTAssertEqual(clear, [])
        comments = FlacTag.comments(in: try Data(contentsOf: url))
        XCTAssertNil(comments["DATE"])
        XCTAssertNil(comments["GENRE"])
        XCTAssertEqual(comments["TITLE"], ["Song"])
        XCTAssertEqual(comments["X-CUSTOM"], ["Keep"])
    }

    func testRevertRestoresTheOriginalTagsInTheFile() throws {
        let path = "Album/01 Song.flac"
        let url = try writeFile(path, data: flac(comments: [
            "TITLE=Original", "ARTIST=Orig Artist", "ALBUM=Orig Album", "ALBUMARTIST=Orig Credit",
            "TRACKNUMBER=3", "DISCNUMBER=1", "X-CUSTOM=Keep=Me",
        ]))
        let id = try insert(
            path, title: "Original", artist: "Orig Artist", album: "Orig Album",
            albumArtist: "Orig Credit", number: 3, disc: 1
        )
        let snapshots = try db.trackInfo(trackIDs: [id])
        let original = try XCTUnwrap(snapshots.first?.values)
        let edit = TrackInfoEdit(fields: .all, values: TrackInfoValues(
            title: "New Title", artist: "New Artist", albumTitle: "New Album",
            albumArtist: "New Credit", trackNumber: 7, discNumber: 2
        ))
        try db.editTrackInfo(trackIDs: [id], edit: edit)
        let saveFailures = TrackTagWriter.applySave(
            snapshots: snapshots, edit: edit, year: nil, genre: nil, libraryRoot: libraryRoot
        )
        XCTAssertEqual(saveFailures, [])
        var comments = FlacTag.comments(in: try Data(contentsOf: url))
        XCTAssertEqual(comments["TITLE"], ["New Title"])
        XCTAssertEqual(comments["ALBUMARTIST"], ["New Credit"])
        XCTAssertEqual(comments["TRACKNUMBER"], ["7"])
        XCTAssertEqual(comments["DISCNUMBER"], ["2"])

        let reverted = try db.revertTrackInfo(trackIDs: [id])
        XCTAssertEqual(reverted.paths, [path])
        XCTAssertEqual(reverted.restored.count, 1)
        let restored = try XCTUnwrap(reverted.restored.first)
        XCTAssertEqual(restored.fileURL, path)
        XCTAssertEqual(restored.fields, .all)
        XCTAssertEqual(restored.source, original)
        let revertFailures = TrackTagWriter.applyRevert(reverted.restored, libraryRoot: libraryRoot)

        XCTAssertEqual(revertFailures, [])
        let data = try Data(contentsOf: url)
        comments = FlacTag.comments(in: data)
        XCTAssertEqual(comments["TITLE"], ["Original"])
        XCTAssertEqual(comments["ARTIST"], ["Orig Artist"])
        XCTAssertEqual(comments["ALBUM"], ["Orig Album"])
        XCTAssertEqual(comments["ALBUMARTIST"], ["Orig Credit"])
        XCTAssertEqual(comments["TRACKNUMBER"], ["3"])
        XCTAssertEqual(comments["DISCNUMBER"], ["1"])
        XCTAssertEqual(comments["X-CUSTOM"], ["Keep=Me"])
        XCTAssertEqual(Array(data.suffix(audio.count)), audio)
    }

    func testRevertRemovesTagsTheFileDidNotHave() throws {
        let path = "Album/01 Song.flac"
        let url = try writeFile(path, data: flac(comments: [
            "TITLE=Original", "ARTIST=Orig Artist", "X-CUSTOM=Keep",
        ]))
        let id = try insert(path, title: "Original", artist: "Orig Artist", number: 0)
        let snapshots = try db.trackInfo(trackIDs: [id])
        let edit = TrackInfoEdit(fields: [.trackNumber, .albumArtist, .discNumber], values: TrackInfoValues(
            title: "", artist: "", albumTitle: "", albumArtist: "New Credit", trackNumber: 7, discNumber: 2
        ))
        try db.editTrackInfo(trackIDs: [id], edit: edit)
        let saveFailures = TrackTagWriter.applySave(
            snapshots: snapshots, edit: edit, year: nil, genre: nil, libraryRoot: libraryRoot
        )
        XCTAssertEqual(saveFailures, [])
        var comments = FlacTag.comments(in: try Data(contentsOf: url))
        XCTAssertEqual(comments["TRACKNUMBER"], ["7"])
        XCTAssertEqual(comments["ALBUMARTIST"], ["New Credit"])
        XCTAssertEqual(comments["DISCNUMBER"], ["2"])

        let reverted = try db.revertTrackInfo(trackIDs: [id])
        XCTAssertEqual(TrackTagWriter.applyRevert(reverted.restored, libraryRoot: libraryRoot), [])

        comments = FlacTag.comments(in: try Data(contentsOf: url))
        XCTAssertNil(comments["TRACKNUMBER"])
        XCTAssertNil(comments["ALBUMARTIST"])
        XCTAssertNil(comments["DISCNUMBER"])
        XCTAssertEqual(comments["TITLE"], ["Original"])
        XCTAssertEqual(comments["X-CUSTOM"], ["Keep"])
    }

    func testRemoteAndNonFlacSongsAreSkipped() throws {
        let remoteID = try insert("remote://server/song", title: "Remote", number: 1)
        let wave = Data("RIFF0000WAVEfmt ".utf8)
        let mp3Path = "Album/song.mp3"
        let mp3URL = try writeFile(mp3Path, data: wave)
        let mp3ID = try insert(mp3Path, title: "Old MP3", number: 1, codec: "MP3")
        let wavPath = "Album/song.wav"
        let wavURL = try writeFile(wavPath, data: wave)
        let wavID = try insert(wavPath, title: "Old WAV", number: 2, codec: "WAV")
        let ids = [remoteID, mp3ID, wavID]
        let snapshots = try db.trackInfo(trackIDs: ids)
        let edit = TrackInfoEdit(fields: [.title], values: TrackInfoValues(
            title: "Edited", artist: "", albumTitle: "", albumArtist: nil, trackNumber: 0, discNumber: nil
        ))
        try db.editTrackInfo(trackIDs: ids, edit: edit)
        let failures = TrackTagWriter.applySave(
            snapshots: snapshots, edit: edit, year: nil, genre: nil, libraryRoot: libraryRoot
        )

        XCTAssertEqual(failures, [])
        XCTAssertEqual(try Data(contentsOf: mp3URL), wave)
        XCTAssertEqual(try Data(contentsOf: wavURL), wave)
        XCTAssertEqual(snapshots.map(\.values.title), ["Remote", "Old MP3", "Old WAV"])
        XCTAssertEqual(try db.trackInfo(trackIDs: ids).map(\.values.title), ["Edited", "Edited", "Edited"])
    }

    func testTagFailuresAreReportedWhileTheEditStands() throws {
        let malformedPath = "Broken/broken.flac"
        let malformedData = Data(Array("fLaC".utf8) + [0x00, 0x00, 0x00])
        let malformedURL = try writeFile(malformedPath, data: malformedData)
        let missingPath = "Missing/missing.flac"
        let lockedDirectory = libraryRoot.appendingPathComponent("Locked", isDirectory: true)
        try FileManager.default.createDirectory(at: lockedDirectory, withIntermediateDirectories: true)
        let lockedURL = lockedDirectory.appendingPathComponent("locked.flac")
        let lockedData = flac(comments: ["TITLE=Locked"])
        try lockedData.write(to: lockedURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: lockedDirectory.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lockedDirectory.path)
        }
        let ids = [
            try insert(malformedPath, title: "A"),
            try insert(missingPath, title: "B"),
            try insert("Locked/locked.flac", title: "C"),
        ]
        let snapshots = try db.trackInfo(trackIDs: ids)
        let edit = TrackInfoEdit(fields: [.title], values: TrackInfoValues(
            title: "Edited", artist: "", albumTitle: "", albumArtist: nil, trackNumber: 0, discNumber: nil
        ))
        try db.editTrackInfo(trackIDs: ids, edit: edit)
        let failures = TrackTagWriter.applySave(
            snapshots: snapshots, edit: edit, year: nil, genre: nil, libraryRoot: libraryRoot
        )

        let byPath = Dictionary(uniqueKeysWithValues: failures.map { ($0.path, $0.error) })
        XCTAssertEqual(byPath, [
            malformedPath: .malformed, missingPath: .unreadable, "Locked/locked.flac": .unwritable,
        ])
        XCTAssertEqual(try Data(contentsOf: malformedURL), malformedData)
        XCTAssertEqual(try Data(contentsOf: lockedURL), lockedData)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: lockedDirectory.path).sorted(), ["locked.flac"])
        XCTAssertEqual(try db.trackInfo(trackIDs: ids).map(\.values.title), ["Edited", "Edited", "Edited"])
    }
}
