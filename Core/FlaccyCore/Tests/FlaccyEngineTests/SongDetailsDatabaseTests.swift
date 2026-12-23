import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

/// The year and the genres the songs' own files state, what an album shows from them, and whose word goes before theirs. Mirrors
/// the tests of `linux/library/src/db/song_details.rs`.
final class SongDetailsDatabaseTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-details-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func details(_ year: String, _ genre: String) -> SongDetails {
        SongDetails(year: year.isEmpty ? nil : year, genre: genre.isEmpty ? nil : genre)
    }

    @discardableResult
    private func insert(
        _ path: String, by artist: String = "Band", on album: String, credit: String? = nil, _ tagged: SongDetails?
    ) throws -> Int64 {
        try XCTUnwrap(db.insertTrack(TrackRecord(
            fileURL: path, title: path, artist: artist, albumTitle: album, albumArtist: credit, trackNumber: 1, duration: 100,
            dateAdded: Date(), playCount: 0, aiAnalyzed: false, codec: "FLAC", tagged: tagged
        )).id)
    }

    private func reread(
        _ path: String, by artist: String = "Band", on album: String, credit: String? = nil, cover: Data? = nil, _ tagged: SongDetails?
    ) throws {
        try db.refreshMetadata(relativePath: path, with: TrackMetadataRefresh(
            title: path, artist: artist, albumTitle: album, albumArtist: credit, trackNumber: 1, duration: 100, artworkData: cover,
            codec: "FLAC", bitDepth: 16, sampleRate: 44_100, channels: 2, tagged: tagged
        ))
    }

    /// The year and genre the library shows for the album titled `title`.
    private func shown(_ title: String) throws -> SongDetails {
        let album = try XCTUnwrap(db.fetchAlbumsWithTracksLightweight().first { $0.title == title })
        return SongDetails(year: album.info?.year, genre: album.info?.genre)
    }

    private func lookUp(_ title: String, by artist: String = "Band", year: String?, genre: String?) throws {
        try db.applyAlbumEnrichment(
            title: title, artist: artist, coverArtURL: nil, coverArtData: nil, musicBrainzID: nil, year: year, genre: genre,
            record: EnrichmentRecord(scope: .album, key: EnrichmentKey.album(title: title, artist: artist))
        )
    }

    private func forgetWhatTheSongsState() throws {
        try db.dbQueue.write { try $0.execute(sql: "UPDATE tracks SET taggedYear = NULL, taggedGenre = NULL") }
    }

    private func tagged(_ path: String) throws -> [String?] {
        let song = try XCTUnwrap(db.fetchAllTracks().first { $0.fileURL == path })
        return [song.taggedYear, song.taggedGenre]
    }

    func testAnAlbumShowsWhatItsSongsStateUntilSomebodySaysOtherwise() throws {
        let ids = try [details("1973", "Rock; Pop"), details("1973", "Rock"), details("", "")].enumerated().map { number, tagged in
            try insert("Tide/\(number).flac", on: "Tide", tagged)
        }
        XCTAssertEqual(try shown("Tide"), details("1973", "Rock; Pop"))
        XCTAssertEqual(try tagged("Tide/1.flac"), ["1973", "Rock"])
        XCTAssertEqual(try tagged("Tide/2.flac"), ["", ""])

        try lookUp("Tide", year: "1974", genre: nil)
        XCTAssertEqual(try shown("Tide"), details("1974", "Rock; Pop"))
        try db.setAlbumDetails(trackIDs: ids, displayTitle: "Tide", displayArtist: "Band", year: .some(nil), genre: .some("Soul"))
        XCTAssertEqual(try shown("Tide"), details("", "Soul"))
        try lookUp("Tide", year: "1974", genre: "Funk")
        XCTAssertEqual(try shown("Tide"), details("", "Soul"))
    }

    func testWhatIsKnownAboutAnAlbumCountsWhatItsSongsState() throws {
        let various = AlbumCredit.variousArtists
        try insert("Score/1.flac", by: "One", on: "Score (Disc 1)", credit: various, details("1999", ""))
        try insert("Score/2.flac", by: "Two", on: "Score (Disc 2)", credit: various, details("", "Score"))
        try insert("Other/1.flac", by: "One", on: "Score", credit: "One", details("1950", "Swing"))
        try insert("Scores/1.flac", by: "Two", on: "Scores", details("1960", "Jazz"))
        let plain = try insert("Plain/1.flac", by: "Three", on: "Plain", details("", ""))
        func known(_ title: String, _ artist: String) throws -> [String] {
            let status = try db.fetchAlbumInfoStatus(title: title, artist: artist)
            let texts = [(status.year, status.isYearKnown), (status.genre, status.isGenreKnown)]
            return texts.map { text, isKnown in isKnown ? text ?? "cleared" : text.map { "\($0), not known" } ?? "unknown" }
        }
        XCTAssertEqual(try known("Score", various), ["1999", "Score"])
        XCTAssertEqual(try known("Score", "two"), ["1999", "Score"])
        XCTAssertEqual(try known("Score (Disc 1)", "One"), ["1999", "unknown"])
        XCTAssertEqual(try known("Score", "Nobody"), ["unknown", "unknown"])
        XCTAssertEqual(try known("Plain", "Three"), ["unknown", "unknown"])
        XCTAssertEqual(try known("", "Two"), ["unknown", "unknown"])

        try lookUp("Plain", by: "Three", year: nil, genre: "Folk")
        XCTAssertEqual(try known("Plain", "Three"), ["unknown", "Folk"])
        try db.setAlbumDetails(trackIDs: [plain], displayTitle: "Plain", displayArtist: "Three", year: .some(nil), genre: nil)
        XCTAssertEqual(try known("Plain", "Three"), ["cleared", "Folk"])
    }

    func testASongFromBeforeIsAskedOnce() throws {
        for path in ["b.flac", "a.flac", "c.flac"] { try insert(path, on: "Tide", nil) }
        try db.dbQueue.write { try $0.execute(sql: "UPDATE tracks SET remoteServer = 'home' WHERE fileURL = 'c.flac'") }
        XCTAssertEqual(try unasked(), ["a.flac", "b.flac"])

        try db.keepSongDetails(["a.flac": details("1999", ""), "gone.flac": details("1", "x")])
        XCTAssertEqual(try unasked(), ["b.flac"])
        XCTAssertTrue(try db.hasUnaskedSongs())
        try db.keepSongDetails(["a.flac": details("2000", "Pop"), "b.flac": details("", "")])
        XCTAssertEqual(try unasked(), [])
        XCTAssertFalse(try db.hasUnaskedSongs())
        XCTAssertEqual(try shown("Tide"), details("1999", ""))

        try insert("d.flac", on: "Tide", details("", ""))
        XCTAssertEqual(try unasked(), [], "a scan asks as it reads the tags")
        try reread("d.flac", on: "Tide", nil)
        XCTAssertEqual(try unasked(), ["d.flac"], "a file that could not be read has said nothing")
        try db.forgetSongDetails(of: ["a.flac", "gone.flac"])
        XCTAssertEqual(try unasked(), ["a.flac", "d.flac"])
    }

    private func unasked() throws -> [String] {
        try db.songsWithoutDetails().map(\.path)
    }

    /// A song without a length was filed by its name, whatever the AI cleanup made of that name since.
    func testASongFiledByItsNameTakesItsTagsWhenItsFileAnswers() throws {
        try db.insertTracks([TrackRecord(
            fileURL: "One/Two/03.mp3", title: "03", artist: "One", albumTitle: "Two", trackNumber: 0, duration: 0,
            dateAdded: Date(), playCount: 4, aiAnalyzed: false
        )])
        try insert("One/Two/04.mp3", on: "Two", nil)
        XCTAssertEqual(try db.songsWithoutDetails().map(\.isFiledByName), [true, false])
        try db.applyIdentification(fileURL: "One/Two/03.mp3", title: "Three", artist: "One", albumTitle: "Two", trackNumber: 3)
        try reread("One/Two/03.mp3", by: "Band", on: "Tide", details("1973", "Soul"))
        let song = try XCTUnwrap(db.fetchAllTracks().first { $0.fileURL == "One/Two/03.mp3" })
        XCTAssertEqual([song.artist, song.albumTitle], ["Band", "Tide"])
        XCTAssertEqual(song.duration, 100)
        XCTAssertEqual(song.playCount, 4)
        XCTAssertEqual(try shown("Tide"), details("1973", "Soul"))
    }

    /// The name the person gave an album is the one its songs are filed under, whatever their files go on saying.
    func testNewTagsSpeakForAnAlbumThePersonRenamed() throws {
        let id = try insert("1.flac", on: "Tide", credit: "Band", details("1999", "Rock"))
        let name = TrackInfoValues(title: "", artist: "", albumTitle: "Tide (Remaster)", albumArtist: nil, trackNumber: 0, discNumber: nil)
        try db.editTrackInfo(trackIDs: [id], edit: TrackInfoEdit(fields: .albumTitle, values: name))
        try lookUp("Tide (Remaster)", year: "1980", genre: nil)
        try reread("1.flac", on: "Tide", credit: "Band", cover: Data([1]), details("2011", "Rock"))
        XCTAssertEqual(try shown("Tide (Remaster)"), details("2011", "Rock"))
        XCTAssertTrue(try db.hasAlbumCover(title: "Tide (Remaster)", artist: "Band"))
        XCTAssertFalse(try db.hasAlbumCover(title: "Tide", artist: "Band"))
    }

    func testWhatAServerSaysFillsOnlyWhatTheSongsHereDoNotState() throws {
        try insert("1.flac", on: "Tide", details("", "Jazz"))
        try insert("2.flac", on: "Reef", details("1959", "Jazz"))
        XCTAssertEqual(try db.adoptServerAlbumDetails([
            (path: "1.flac", year: "1960", genre: "Pop"), (path: "2.flac", year: "1960", genre: "Pop"), (path: "gone.flac", year: "1", genre: "x"),
        ]), 1)
        XCTAssertEqual(try shown("Tide"), details("1960", "Jazz"))
        XCTAssertEqual(try shown("Reef"), details("1959", "Jazz"))
        XCTAssertNil(try db.fetchAlbumInfo(title: "Reef", artist: "Band"))
    }

    func testNewTagsTakeThePlaceOfWhatAnAlbumWasGivenOnceMostOfItSaysSo() throws {
        func retag(_ number: Int, on album: String = "Tide", _ tagged: SongDetails) throws {
            try reread("Tide/\(number).flac", on: album, credit: "Band", tagged)
        }
        for number in 0..<4 { try insert("Tide/\(number).flac", on: "Tide", credit: "Band", details("2011", "Rock")) }
        try lookUp("Tide", year: "1999", genre: "rock & roll; Pop")

        try retag(0, details("2011", "Rock"))
        XCTAssertEqual(try shown("Tide"), details("1999", "rock & roll; Pop"), "tags that say the same change nothing")
        for number in 0..<2 {
            try retag(number, details("1973", "Pop; Rock and Roll"))
            XCTAssertEqual(try shown("Tide"), details("1999", "rock & roll; Pop"), "half the songs do not speak for the album")
        }
        try retag(2, details("1973", "Pop; Rock and Roll"))
        XCTAssertEqual(try shown("Tide"), details("1973", "rock & roll; Pop"), "the same genres in other words are no news")
        for number in 0..<3 { try retag(number, details("", "Soul")) }
        XCTAssertEqual(try shown("Tide"), details("2011", "Soul"))

        try lookUp("Reef", year: "1980", genre: "Jazz")
        try retag(3, on: "Reef", details("2005", "Funk"))
        XCTAssertEqual(try shown("Reef"), details("1980", "Jazz"), "a song that joins an album says nothing against it")
    }

    func testNewTagsSpeakForACompilationWhoseTagsNameNoCredit() throws {
        let performers = ["Ada", "Bo", "Cy", "Di"]
        for (number, performer) in performers.enumerated() {
            try insert("Score/\(number).flac", by: performer, on: "Score", details("2011", ""))
        }
        try insert("Other/1.flac", by: "Ada", on: "Score", credit: "Ada", details("", ""))
        try db.resolveAlbumCredits()
        let shelves = [AlbumCredit.variousArtists, "Ada", "Bo"]
        for artist in shelves { try lookUp("Score", by: artist, year: "2007", genre: nil) }

        func years() throws -> [String?] {
            try shelves.map { try db.fetchAlbumInfo(title: "Score", artist: $0)?.year }
        }
        for number in 0..<2 { try reread("Score/\(number).flac", by: performers[number], on: "Score", details("1999", "")) }
        XCTAssertEqual(try years(), ["2007", "2007", "2007"], "half the songs do not speak for the album, nor one for itself")
        try reread("Score/2.flac", by: "Cy", on: "Score", details("1999", ""))
        XCTAssertEqual(try years(), [nil, nil, nil])
        try db.resolveAlbumCredits()
        let album = try XCTUnwrap(db.fetchAlbumsWithTracksLightweight().first { $0.artist == AlbumCredit.variousArtists })
        XCTAssertEqual(album.info?.year, "1999")
    }

    func testASongNeverAskedBeforeLeavesWhatItsAlbumWasGiven() throws {
        try insert("1.flac", on: "Tide", credit: "Band", nil)
        try lookUp("Tide", year: "1999", genre: "Rock")
        try reread("1.flac", on: "Tide", credit: "Band", details("2011", "Pop"))
        XCTAssertEqual(try shown("Tide"), details("1999", "Rock"))
        XCTAssertEqual(try tagged("1.flac"), ["2011", "Pop"])
    }

    func testAnAnalyzedSongStillFollowsItsOwnFilesYearAndGenres() throws {
        try insert("1.flac", on: "Tide", details("1999", "Rock"))
        try db.applyIdentification(fileURL: "1.flac", title: "One", artist: "Band", albumTitle: "Tide", trackNumber: 1)
        try reread("1.flac", by: "Someone", on: "Something", details("1973", "Soul"))
        XCTAssertEqual(try shown("Tide"), details("1973", "Soul"))
    }

    func testAnOlderLibraryIsNotAskedAboutTheGenresItWasAskedAbout() throws {
        let path = directory.appendingPathComponent("older.sqlite").path
        var configuration = Configuration()
        configuration.prepareDatabase { $0.add(function: DatabaseManager.enrichmentKeyNormalizer) }
        let queue = try DatabaseQueue(path: path, configuration: configuration)
        try DatabaseManager.migrator().migrate(queue, upTo: "v41")
        let settled = EnrichmentKey.album(title: "Tide", artist: "Band")
        try queue.write { db in
            try db.execute(
                sql: "INSERT INTO enrichmentState (scope, key, version, status, attempts, fields) VALUES ('album', ?, 2, 1, 1, 3)",
                arguments: [settled]
            )
            try db.execute(sql: """
                INSERT INTO tracks (fileURL, title, artist, albumTitle, trackNumber, duration, dateAdded)
                VALUES ('1.flac', 'One', 'Band', 'Tide', 1, 100, '2026-01-01 00:00:00.000')
                """)
        }
        try queue.close()

        let newer = try DatabaseManager(path: path)
        let record = try XCTUnwrap(newer.fetchEnrichmentRecord(scope: .album, key: settled))
        XCTAssertEqual(record.fields, [.cover, .year, .genreAsked])
        XCTAssertFalse(EnrichmentPolicy.isDue(record, scope: .album, now: Date()))
        XCTAssertEqual(try newer.songsWithoutDetails().map(\.path), ["1.flac"])
    }

    func testACoverIsFoundWithoutAskingTheSongs() throws {
        try insert("1.flac", on: "Tide", details("1999", "Rock"))
        XCTAssertFalse(try db.hasAlbumCover(title: "Tide", artist: "Band"))
        try lookUp("Tide", year: "1999", genre: nil)
        XCTAssertFalse(try db.hasAlbumCover(title: "Tide", artist: "Band"))
        try db.saveAlbumCoverArtIfMissing(title: "Tide", artist: "Band", data: Data([1]))
        XCTAssertTrue(try db.hasAlbumCover(title: "Tide", artist: "Band"))
        XCTAssertTrue(try db.fetchAlbumInfoStatus(title: "Tide", artist: "Band").hasCover)
    }
}
