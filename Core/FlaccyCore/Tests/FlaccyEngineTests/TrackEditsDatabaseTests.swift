import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

/// Get Info over a real database: an edit outlasts every pass that rewrites a song's details, Revert goes back to
/// what the latest pass said, and a renamed song or album keeps what belongs to it. Mirrors the tests in
/// `linux/library/src/db/track_edits.rs`.
final class TrackEditsDatabaseTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-edits-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    @discardableResult
    private func insert(
        _ path: String, title: String, artist: String = "Artist", album: String = "Album", number: Int = 1
    ) throws -> Int64 {
        try XCTUnwrap(db.insertTrack(TrackRecord(
            fileURL: path, title: title, artist: artist, albumTitle: album, trackNumber: number,
            duration: 200, dateAdded: Date(), playCount: 0, aiAnalyzed: false, codec: "FLAC"
        )).id)
    }

    private func info(_ id: Int64) throws -> TrackInfoSnapshot {
        try XCTUnwrap(db.trackInfo(trackIDs: [id]).first)
    }

    private func edit(_ fields: TrackInfoField, _ change: (inout TrackInfoValues) -> Void, on id: Int64) throws {
        var values = try info(id).values
        change(&values)
        try db.editTrackInfo(trackIDs: [id], edit: TrackInfoEdit(fields: fields, values: values))
    }

    private func refresh(_ path: String, title: String, artist: String, album: String, number: Int) -> TrackMetadataRefresh {
        TrackMetadataRefresh(
            title: title, artist: artist, albumTitle: album, albumArtist: nil, trackNumber: number,
            duration: 200, artworkData: nil, codec: "FLAC", bitDepth: 16, sampleRate: 44_100, channels: 2
        )
    }

    func testAnEditIsStoredAndMarked() throws {
        let id = try insert("a.flac", title: "Track 01")
        try edit([.title, .trackNumber], { $0.title = "Intro"; $0.trackNumber = 7 }, on: id)

        let stored = try info(id)
        XCTAssertEqual(stored.values.title, "Intro")
        XCTAssertEqual(stored.values.trackNumber, 7)
        XCTAssertEqual(stored.edited, [.title, .trackNumber])
    }

    func testAReTagLeavesEditedFieldsAndUpdatesTheRest() throws {
        let id = try insert("a.flac", title: "Track 01", artist: "Unknown")
        try edit(.title, { $0.title = "Intro" }, on: id)

        try db.refreshMetadata(relativePath: "a.flac", with: refresh("a.flac", title: "Intro (2011)", artist: "M83", album: "Hurry Up", number: 1))

        let stored = try info(id).values
        XCTAssertEqual(stored.title, "Intro")
        XCTAssertEqual(stored.artist, "M83")
        XCTAssertEqual(stored.albumTitle, "Hurry Up")
    }

    func testTheIdentificationPassCannotRenameAnEditedSong() throws {
        let id = try insert("a.flac", title: "Track 01")
        try edit([.title, .artist], { $0.title = "Intro"; $0.artist = "M83" }, on: id)

        try db.applyIdentification(fileURL: "a.flac", title: "Wrong", artist: "Wrong", albumTitle: "Guessed", trackNumber: 4)

        let stored = try info(id).values
        XCTAssertEqual(stored.title, "Intro")
        XCTAssertEqual(stored.artist, "M83")
        XCTAssertEqual(stored.albumTitle, "Guessed")
        XCTAssertEqual(stored.trackNumber, 4)
    }

    func testRevertGoesBackToWhatTheLatestPassSaid() throws {
        let id = try insert("a.flac", title: "Track 01")
        try edit(.title, { $0.title = "Intro" }, on: id)
        try db.refreshMetadata(relativePath: "a.flac", with: refresh("a.flac", title: "Intro (Retagged)", artist: "Artist", album: "Album", number: 1))
        XCTAssertEqual(try info(id).values.title, "Intro")

        let result = try db.revertTrackInfo(trackIDs: [id])

        XCTAssertEqual(result.paths, ["a.flac"])
        let stored = try info(id)
        XCTAssertEqual(stored.values.title, "Intro (Retagged)")
        XCTAssertEqual(stored.edited, [])
    }

    func testRevertWithNoNewerPassRestoresTheOriginal() throws {
        let id = try insert("a.flac", title: "Track 01", number: 3)
        try edit([.title, .trackNumber, .discNumber], { $0.title = "Intro"; $0.trackNumber = 9; $0.discNumber = 2 }, on: id)
        try edit(.title, { $0.title = "Intro, again" }, on: id)

        try db.revertTrackInfo(trackIDs: [id])

        let stored = try info(id).values
        XCTAssertEqual(stored.title, "Track 01")
        XCTAssertEqual(stored.trackNumber, 3)
        XCTAssertNil(stored.discNumber)
    }

    func testAnAlbumArtistSetByHandSurvivesTheCreditPass() throws {
        let first = try insert("Score/1.flac", title: "One", artist: "Composer A", album: "Score")
        let second = try insert("Score/2.flac", title: "Two", artist: "Composer B", album: "Score")
        try db.resolveAlbumCredits()
        XCTAssertEqual(try info(first).values.albumArtist, AlbumCredit.variousArtists)

        try db.editTrackInfo(
            trackIDs: [first, second],
            edit: TrackInfoEdit(fields: .albumArtist, values: TrackInfoValues(
                title: "", artist: "", albumTitle: "", albumArtist: "Hans Zimmer", trackNumber: 0, discNumber: nil
            ))
        )
        let before = try db.dbQueue.read { $0.totalChangesCount }
        XCTAssertEqual(try db.resolveAlbumCredits(), 0)
        XCTAssertEqual(try db.dbQueue.read { $0.totalChangesCount }, before)
        XCTAssertEqual(try info(first).values.albumArtist, "Hans Zimmer")
        XCTAssertEqual(try info(second).values.albumArtist, "Hans Zimmer")
    }

    func testClearingTheAlbumArtistHoldsNone() throws {
        let first = try insert("Score/1.flac", title: "One", artist: "Composer A", album: "Score")
        try insert("Score/2.flac", title: "Two", artist: "Composer B", album: "Score")
        try db.resolveAlbumCredits()

        try edit(.albumArtist, { $0.albumArtist = nil }, on: first)
        try db.resolveAlbumCredits()

        XCTAssertNil(try info(first).values.albumArtist)
    }

    func testAnAlbumEditLeavesEachTitleAlone() throws {
        let first = try insert("x/1.flac", title: "One", album: "Hurry Up")
        let second = try insert("x/2.flac", title: "Two", album: "Hurry Up, We're Dreaming")

        try db.editTrackInfo(
            trackIDs: [first, second],
            edit: TrackInfoEdit(fields: .albumTitle, values: TrackInfoValues(
                title: "", artist: "", albumTitle: "Hurry Up, We're Dreaming", albumArtist: nil, trackNumber: 0, discNumber: nil
            ))
        )

        XCTAssertEqual(try info(first).values.title, "One")
        XCTAssertEqual(try info(second).values.title, "Two")
        XCTAssertEqual(try info(first).values.albumTitle, "Hurry Up, We're Dreaming")
        XCTAssertEqual(try info(first).edited, .albumTitle)
        XCTAssertEqual(try info(second).edited, .albumTitle)
    }

    func testARenamedAlbumKeepsItsCoverYearAndGenre() throws {
        let id = try insert("a.flac", title: "One", artist: "M83", album: "Hurry Up")
        try db.saveAlbumCoverArtIfMissing(title: "Hurry Up", artist: "M83", data: Data([9, 9]))
        try db.dbQueue.write { db in
            try db.execute(sql: "UPDATE albumInfo SET year = '2011', genre = 'Dream Pop' WHERE title = 'Hurry Up'")
        }

        try edit(.albumTitle, { $0.albumTitle = "Hurry Up, We're Dreaming" }, on: id)

        XCTAssertEqual(try db.fetchAlbumArtwork(title: "Hurry Up, We're Dreaming", artist: "M83"), Data([9, 9]))
        let row = try db.dbQueue.read { db in
            try Row.fetchOne(db, sql: "SELECT year, genre FROM albumInfo WHERE title = ? AND artist = 'M83'", arguments: ["Hurry Up, We're Dreaming"])
        }
        XCTAssertEqual(row?["year"] as String?, "2011")
        XCTAssertEqual(row?["genre"] as String?, "Dream Pop")
    }

    func testMovingASongOntoAnAlbumNeverReplacesItsCover() throws {
        let id = try insert("a.flac", title: "One", artist: "M83", album: "Single")
        try insert("b.flac", title: "Two", artist: "M83", album: "Album")
        try db.saveAlbumCoverArtIfMissing(title: "Single", artist: "M83", data: Data([1]))
        try db.saveAlbumCoverArtIfMissing(title: "Album", artist: "M83", data: Data([2]))

        try edit(.albumTitle, { $0.albumTitle = "Album" }, on: id)

        XCTAssertEqual(try db.fetchAlbumArtwork(title: "Album", artist: "M83"), Data([2]))
    }

    func testARenamedSongKeepsItsVolume() throws {
        let id = try insert("a.flac", title: "Track 01", artist: "M83")
        try db.setSongGain(title: "Track 01", artist: "M83", tenths: 35)

        try edit(.title, { $0.title = "Intro" }, on: id)

        XCTAssertEqual(try db.songGain(title: "Intro", artist: "M83"), 35)
        XCTAssertEqual(try db.songGain(title: "Track 01", artist: "M83"), 0)
    }

    func testAVolumeStaysWithAnotherCopyOfTheOldName() throws {
        let id = try insert("a.flac", title: "Track 01", artist: "M83")
        try insert("b.flac", title: "Track 01", artist: "M83", album: "Other")
        try db.setSongGain(title: "Track 01", artist: "M83", tenths: -20)

        try edit(.title, { $0.title = "Intro" }, on: id)

        XCTAssertEqual(try db.songGain(title: "Intro", artist: "M83"), -20)
        XCTAssertEqual(try db.songGain(title: "Track 01", artist: "M83"), -20)
    }

    func testAlbumDetailsAreSetUnderEveryKeyAndOutlastEnrichment() throws {
        let first = try insert("s/1.flac", title: "One", artist: "Composer A", album: "Score")
        let second = try insert("s/2.flac", title: "Two", artist: "Composer B", album: "Score")
        try db.resolveAlbumCredits()

        try db.setAlbumDetails(
            trackIDs: [first, second], displayTitle: "Score", displayArtist: AlbumCredit.variousArtists,
            year: .some("2007"), genre: .some("Soundtrack")
        )
        let albums = try db.fetchAlbumsWithTracksLightweight()
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums.first?.info?.year, "2007")
        XCTAssertEqual(albums.first?.info?.genre, "Soundtrack")
        XCTAssertEqual(albums.first?.artist, AlbumCredit.variousArtists)

        let years = try db.dbQueue.read { db in
            try String.fetchAll(db, sql: "SELECT year FROM albumInfo WHERE title = 'Score'")
        }
        XCTAssertEqual(Set(years), ["2007"])
        XCTAssertGreaterThanOrEqual(years.count, 3)
    }

    func testDeletingASongDropsItsEdits() throws {
        let id = try insert("a.flac", title: "Track 01")
        try edit(.title, { $0.title = "Intro" }, on: id)

        try db.deleteTrack(id: id)

        let left = try db.dbQueue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM trackEdits") }
        XCTAssertEqual(left, 0)
    }

    func testAHandSetDiscOrdersAndSectionsLocalSongs() throws {
        let a = try insert("Album/01.flac", title: "A", number: 1)
        let b = try insert("Album/02.flac", title: "B", number: 2)
        let c = try insert("Album/03.flac", title: "C", number: 1)
        try edit(.discNumber, { $0.discNumber = 1 }, on: a)
        try edit(.discNumber, { $0.discNumber = 1 }, on: b)
        try edit(.discNumber, { $0.discNumber = 2 }, on: c)

        let tracks = try XCTUnwrap(db.fetchAlbumsWithTracksLightweight().first?.tracks)
        XCTAssertEqual(tracks.map(\.title), ["A", "B", "C"])
        let sections = TrackOrdering.sections(tracks, number: { $0.trackNumber }, path: { $0.fileURL }, disc: { $0.discNumber })
        XCTAssertEqual(sections?.map(\.label), ["Disc 1", "Disc 2"])
    }
}
