import FlaccyCore
import XCTest
@testable import FlaccyEngine

/// What a person put behind Now Playing, and which choice decides for a song.
final class PlayerBackdropDatabaseTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!
    private let song = BackdropSubject(artist: "Radiohead", album: "In Rainbows", credit: "Radiohead")
    private let sameArtist = BackdropSubject(artist: "Radiohead", album: "Kid A", credit: "Radiohead")
    private let other = BackdropSubject(artist: "Burial", album: "Untrue", credit: "Burial")
    private let picture = Data([1, 2, 3])

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-backdrops-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func save(_ scope: BackdropScope, _ subject: BackdropSubject, credit: String = "") throws {
        try db.savePlayerBackdrop(BackdropChoice(scope: scope, kind: .picture, credit: credit), picture: picture, of: subject)
    }

    private func scope(_ subject: BackdropSubject) throws -> BackdropScope? {
        try db.playerBackdrop(for: subject)?.scope
    }

    func testAnAlbumDecidesBeforeItsArtistAndTheArtistBeforeEverything() throws {
        try save(.everything, song)
        try save(.artist, song)
        try save(.album, song)
        XCTAssertEqual(try scope(song), .album)
        XCTAssertEqual(try scope(sameArtist), .artist)
        XCTAssertEqual(try scope(other), .everything)
        XCTAssertEqual(try db.playerBackdropPicture(.album, of: song), picture)
    }

    func testAPickIsSeenAtOnceEvenWhereANarrowerOneStood() throws {
        try save(.album, song)
        try save(.artist, song)
        XCTAssertEqual(try scope(song), .artist)
        try save(.album, sameArtist)
        try save(.everything, song)
        XCTAssertEqual(try scope(song), .everything)
        XCTAssertEqual(try scope(sameArtist), .album)
    }

    func testAutomaticForAnArtistHoldsAgainstTheChoiceForEverything() throws {
        try save(.everything, other)
        try save(.artist, song)
        try db.resetPlayerBackdrop(.artist, of: song)
        XCTAssertEqual(try db.playerBackdrop(for: song)?.kind, .automatic)
        XCTAssertEqual(try scope(other), .everything)
        try db.resetPlayerBackdrop(.everything, of: song)
        XCTAssertNil(try db.playerBackdrop(for: song))
        XCTAssertNil(try db.playerBackdrop(for: other))
    }

    func testMovingAChoiceKeepsItsPictureAndStrength() throws {
        try save(.artist, song, credit: "Someone")
        try db.setPlayerBackdropStrength(80, .artist, of: song)
        try db.movePlayerBackdrop(from: .artist, to: .album, of: song)
        XCTAssertEqual(
            try db.playerBackdrop(for: song), BackdropChoice(scope: .album, kind: .picture, strength: 80, credit: "Someone")
        )
        XCTAssertEqual(try db.playerBackdropPicture(.album, of: song), picture)
        XCTAssertNil(try db.playerBackdrop(for: sameArtist))
    }

    func testASongWithNoAlbumOffersNone() throws {
        let loose = BackdropSubject(artist: "Radiohead", album: "", credit: "")
        XCTAssertEqual(loose.scopes, [.artist, .everything])
        try save(.album, loose)
        XCTAssertNil(try db.playerBackdrop(for: loose))
    }
}
