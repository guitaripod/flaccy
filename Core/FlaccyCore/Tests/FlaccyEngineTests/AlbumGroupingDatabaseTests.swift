import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

/// A multi-disc release is one album. The disc marker on the album title and
/// the spellings of the compilation credit must not split it into one card per
/// disc, which is how a four-disc soundtrack read as four albums.
final class AlbumGroupingDatabaseTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-grouping-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func insertDiscs(_ discs: Int, tag: (Int) -> String) throws {
        for disc in 1...discs {
            for number in 1...3 {
                try db.insertTrack(TrackRecord(
                    fileURL: "Score/Disc \(disc)/\(number).flac",
                    title: "Track \(disc)-\(number)",
                    artist: "Composer \(number)",
                    albumTitle: "Score (Disc \(disc))",
                    albumArtist: tag(disc),
                    trackNumber: number,
                    duration: 100,
                    dateAdded: Date(),
                    playCount: 0,
                    aiAnalyzed: false,
                    codec: "FLAC"
                ))
            }
        }
    }

    func testTheDiscsOfOneReleaseGroupAsOneAlbum() throws {
        try insertDiscs(4) { $0 == 1 ? "Various" : "Various Artists" }
        try db.resolveAlbumCredits()

        let albums = try db.fetchAlbumsWithTracksLightweight()
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums.first?.tracks.count, 12)
    }

    func testDiscTitlesAloneGroupWithoutADiscTag() throws {
        try insertDiscs(4) { _ in "Various Artists" }

        let albums = try db.fetchAlbumsWithTracksLightweight()
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums.first?.tracks.count, 12)
    }

    func testTheGroupingKeyFoldsDiscMarkersAndCase() {
        XCTAssertEqual(
            DatabaseManager.albumGroupingKey(albumTitle: "Score (Disc 1)", credit: "Various Artists"),
            DatabaseManager.albumGroupingKey(albumTitle: "score - CD 4", credit: "Various Artists")
        )
        XCTAssertNotEqual(
            DatabaseManager.albumGroupingKey(albumTitle: "Greatest Hits Vol. 1", credit: "Band"),
            DatabaseManager.albumGroupingKey(albumTitle: "Greatest Hits Vol. 2", credit: "Band")
        )
    }

    func testAFoldedReleaseFindsTheCoverStoredUnderADiscTitle() throws {
        try db.saveAlbumCoverArtIfMissing(
            title: "Score (Disc 2)", artist: AlbumCredit.variousArtists, data: Data([5, 5])
        )

        XCTAssertEqual(
            try db.fetchAlbumArtwork(title: "Score", artist: AlbumCredit.variousArtists),
            Data([5, 5])
        )
        XCTAssertNil(try db.fetchAlbumArtwork(title: "Other", artist: AlbumCredit.variousArtists))
    }

    private func insert(_ album: String, _ artists: [String]) throws {
        for (index, artist) in artists.enumerated() {
            try db.insertTrack(TrackRecord(
                fileURL: "\(album)/\(index + 1).flac", title: "Song \(index + 1)", artist: artist, albumTitle: album,
                trackNumber: index + 1, duration: 100, dateAdded: Date(), playCount: 0, aiAnalyzed: false, codec: "FLAC"
            ))
        }
    }

    func testAnAlbumIsShownUnderTheWholeNameOfItsArtist() throws {
        try insert("Bookends", ["Simon & Garfunkel", "Simon & Garfunkel", "Simon & Garfunkel feat. Percy Faith"])
        try insert("Timber", ["Pitbull feat. Ke$ha"])
        try insert("Duets", ["Kanye West & Jay-Z", "Kanye West & Rihanna", "Kanye West & Pusha T"])
        try insert("Now 40", ["Oasis", "Blur", "Pulp", "Suede"])
        try db.resolveAlbumCredits()

        let shown = try db.fetchAlbumsWithTracksLightweight().map { [$0.title, $0.artist] }
        XCTAssertEqual(Set(shown), [
            ["Bookends", "Simon & Garfunkel"], ["Timber", "Pitbull"], ["Duets", "Kanye West"],
            ["Now 40", AlbumCredit.variousArtists],
        ])
    }

    /// Ed Sheeran's "+", "÷" and "=" hold no letter or digit and once shared one empty key: the library showed them as one
    /// album, and each could take another's cover.
    func testAlbumsTitledInSignsStayApart() throws {
        for album in ["+", "÷", "÷ (Deluxe)", "=", "-"] { try insert(album, ["Ed Sheeran", "Ed Sheeran"]) }
        try db.resolveAlbumCredits()

        let albums = try db.fetchAlbumsWithTracksLightweight()
        XCTAssertEqual(Set(albums.map(\.title)), ["+", "÷", "÷ (Deluxe)", "=", "-"])
        XCTAssertTrue(albums.allSatisfy { $0.tracks.count == 2 })

        try db.saveAlbumCoverArtIfMissing(title: "+", artist: "Ed Sheeran", data: Data([1]))
        XCTAssertNil(try db.fetchAlbumArtwork(title: "=", artist: "Ed Sheeran"))
        try db.saveAlbumCoverArtIfMissing(title: "÷", artist: "Ed Sheeran", data: Data([2]))
        XCTAssertEqual(try db.fetchAlbumArtwork(title: "÷ (Deluxe)", artist: "Ed Sheeran"), Data([2]))
    }

    /// A row stored before such titles had a key is found under the one it is asked for by now.
    func testAnAlbumTitledInSignsStaysOffTheWantlistOnceItWasTakenOff() throws {
        let nul = "\u{0}"
        let stored = [
            ("album\(nul)edsheeran\(nul)\(nul)gap", "÷ (Deluxe)"), ("album\(nul)sigurros\(nul)", "( )"),
            ("album\(nul)edsheeran\(nul)x\(nul)gap", "x"), ("album\(nul)nobody\(nul)", ""),
            ("album\(nul)edsheeran\(nul)\(nul)top", "+ (Acoustic Version)"),
        ]
        try db.mergeWantlistSuggestions(stored.map { key, title in
            WantlistRecord(
                normKey: key, kind: "album", title: title, artist: "", imageURL: nil, state: "dismissed", source: "gap",
                score: 0, reason: "", playCount: 0, addedAt: Date(), resolvedAt: nil, acknowledged: true
            )
        })
        try db.dbQueue.write { try DatabaseManager.keyWantlistAlbumsTitledInSigns($0) }

        XCTAssertEqual(Set(try db.fetchWantlist(states: ["dismissed"]).map(\.normKey)), [
            "album\(nul)edsheeran\(nul)÷\(nul)gap", "album\(nul)sigurros\(nul)()",
            "album\(nul)edsheeran\(nul)x\(nul)gap", "album\(nul)nobody\(nul)", "album\(nul)edsheeran\(nul)+\(nul)top",
        ])
    }

    /// A cover is stored under each song's own performer, so an album shown under a name no song carries has to look there.
    func testAnAlbumShownWithoutItsGuestsFindsTheCoverItsSongsStored() throws {
        try insert("Timber", ["Pitbull feat. Ke$ha"])
        try insert("Timber (Deluxe)", ["Pitbull"])
        try insert("Timber II", ["Pitbull"])
        try db.saveAlbumCoverArtIfMissing(title: "Timber II", artist: "Pitbull", data: Data([9, 9, 9, 9]))
        XCTAssertNil(try db.fetchAlbumArtwork(title: "Timber", artist: "Pitbull"))

        try db.saveAlbumCoverArtIfMissing(title: "Timber", artist: "Pitbull feat. Ke$ha", data: Data([1, 2]))
        XCTAssertEqual(try db.fetchAlbumArtwork(title: "Timber", artist: "Pitbull"), Data([1, 2]))

        try db.saveCustomCover(Data([7]), forKeys: [(title: "Timber", artist: "Pitbull feat. Ke$ha")])
        XCTAssertEqual(try db.fetchAlbumArtwork(title: "Timber", artist: "Pitbull"), Data([7]))
        XCTAssertNil(try db.fetchAlbumArtwork(title: "Timber", artist: "Kesha"))
    }

    private func store(
        _ title: String, by artist: String, cover: Data? = nil, year: String? = nil, genre: String? = nil
    ) throws {
        try db.dbQueue.write { db in
            try AlbumInfoRecord(title: title, artist: artist, coverArtData: cover, year: year, genre: genre).insert(db)
        }
    }

    /// The album shown as `title`: its artist, year, genre and cover.
    private func shown(_ title: String) throws -> [String?] {
        let album = try XCTUnwrap(try db.fetchAlbumsWithTracksLightweight().first { $0.title == title })
        let cover = try db.fetchAlbumArtwork(title: album.title, artist: album.artist)
        return [album.artist, album.info?.year, album.info?.genre, cover.map { "\(Array($0))" }]
    }

    /// Mirrored in Rust as `what_was_found_under_a_cut_name_dresses_the_release_under_its_whole_one`.
    func testWhatWasFoundUnderACutNameDressesTheReleaseUnderItsWholeOne() throws {
        try insert("Lulu", ["Lou Reed & Metallica"])
        try insert("Hours (Disc 1)", ["Skrillex & Damian Marley"])
        try insert("Hours (Disc 2)", ["Skrillex & Damian Marley"])
        try insert("Montero", ["Lil Nas X feat. Cardi B"])
        try store("Lulu", by: "Lou Reed", cover: Data([1, 2]), year: "2011", genre: "Metal")
        try store("Hours", by: "Skrillex", year: "2012")
        try store("Montero", by: "Lil Nas", year: "2021", genre: "Rap")
        XCTAssertEqual(try shown("Lulu"), ["Lou Reed & Metallica", nil, nil, nil])

        try db.dbQueue.write { try DatabaseManager.handFactsToWholeNames($0) }

        XCTAssertEqual(try shown("Lulu"), ["Lou Reed & Metallica", "2011", "Metal", "[1, 2]"])
        XCTAssertEqual(try shown("Hours"), ["Skrillex & Damian Marley", "2012", nil, nil])
        XCTAssertEqual(try shown("Montero"), ["Lil Nas X", "2021", "Rap", nil])
    }

    /// Mirrored in Rust as `what_a_release_knows_under_its_whole_name_stays`.
    func testWhatAReleaseKnowsUnderItsWholeNameStays() throws {
        try insert("Lulu", ["Lou Reed & Metallica"])
        try insert("Berlin", ["Lou Reed"])
        try store("Lulu", by: "Lou Reed", cover: Data([1, 2]), year: "1999", genre: "Metal")
        try store("Lulu", by: "Lou Reed & Metallica", cover: Data([3]), year: "2011")
        try store("Berlin", by: "Lou Reed", cover: Data([4]), year: "1973")

        try db.dbQueue.write { try DatabaseManager.handFactsToWholeNames($0) }
        try db.dbQueue.write { try DatabaseManager.handFactsToWholeNames($0) }

        XCTAssertEqual(try shown("Lulu"), ["Lou Reed & Metallica", "2011", "Metal", "[3]"])
        XCTAssertEqual(try shown("Berlin"), ["Lou Reed", "1973", nil, "[4]"])
        XCTAssertEqual(try db.dbQueue.read { try AlbumInfoRecord.fetchCount($0) }, 3)
    }

    /// Albums were shown under their most frequent performer, so a cover chosen for a compilation is stored under its
    /// performers. It shows on the compilation, the one over the most songs where theirs differ, and one chosen for a
    /// performer's own album of the same title does not.
    func testACoverChosenForACompilationFollowsItToItsCredit() throws {
        try insert("Score", ["Composer A", "Composer B", "Composer C"])
        try insert("Mix", ["Oasis", "Blur", "Blur", "Pulp", "Suede"])
        try insert("Hits", ["Oasis", "Blur", "Queen"])
        try db.insertTrack(TrackRecord(
            fileURL: "Queen/Hits/1.flac", title: "Own", artist: "Queen", albumTitle: "Hits", trackNumber: 1, duration: 100,
            dateAdded: Date(), playCount: 0, aiAnalyzed: false, codec: "FLAC"
        ))
        try db.resolveAlbumCredits()

        try db.saveCustomCover(Data([4, 2]), forKeys: [(title: "Score", artist: "Composer A"), (title: "Score", artist: "Composer B")])
        XCTAssertEqual(try db.fetchAlbumArtwork(title: "Score", artist: AlbumCredit.variousArtists), Data([4, 2]))

        try db.saveCustomCover(Data([1]), forKeys: [(title: "Mix", artist: "Oasis")])
        try db.saveCustomCover(Data([2]), forKeys: [(title: "Mix", artist: "Blur")])
        XCTAssertEqual(try db.fetchAlbumArtwork(title: "Mix", artist: AlbumCredit.variousArtists), Data([2]))

        try db.saveCustomCover(Data([7]), forKeys: [(title: "Hits", artist: "Queen")])
        XCTAssertNil(try db.fetchAlbumArtwork(title: "Hits", artist: AlbumCredit.variousArtists))
        XCTAssertEqual(try db.fetchAlbumArtwork(title: "Hits", artist: "Queen"), Data([7]))
    }

    func testAWantedAlbumTakesTheNameTheLibraryShowsNowAndADismissedOneStaysAway() throws {
        func gap(_ title: String, by artist: String) -> WantlistRecord {
            WantlistRecord(
                normKey: "album\u{0}simon\u{0}\(title.lowercased())\u{0}gap", kind: WantlistKind.album.rawValue, title: title,
                artist: artist, state: WantlistState.wanted.rawValue, source: WantlistSource.gap.rawValue, score: 1,
                reason: "You own 2 of 9 tracks", playCount: 0, addedAt: Date(), acknowledged: false
            )
        }
        try db.mergeWantlistSuggestions([gap("Bookends", by: "Simon"), gap("Sounds", by: "Simon")])
        try db.updateWantlistState(
            normKey: gap("Sounds", by: "Simon").normKey, state: WantlistState.dismissed.rawValue, resolvedAt: Date()
        )
        try db.mergeWantlistSuggestions([gap("Bookends", by: "Simon & Garfunkel"), gap("Sounds", by: "Simon & Garfunkel")])

        let rows = try db.dbQueue.read { try WantlistRecord.order(Column("title")).fetchAll($0) }
        XCTAssertEqual(rows.map(\.artist), ["Simon & Garfunkel", "Simon"])
        XCTAssertEqual(rows.map(\.state), [WantlistState.wanted.rawValue, WantlistState.dismissed.rawValue])
    }
}
