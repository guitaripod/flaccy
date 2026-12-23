import XCTest
@testable import flaccy

/// Mirrors `folders_out_of_reach` in `linux/library/src/scanner.rs`.
nonisolated final class LibraryFolderListingTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("flaccy-listing-\(UUID().uuidString)", isDirectory: true)
        for song in ["1.flac", "Band/2.flac", "Band/Deep/3.flac", "Else/4.flac", "@eaDir/5.flac"] {
            let file = root.appendingPathComponent(song)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(song.utf8).write(to: file)
        }
        try Data("picture".utf8).write(to: root.appendingPathComponent("Else/cover.jpg"))
    }

    override func tearDownWithError() throws {
        try setPermissions(0o755, of: "Band")
        try FileManager.default.removeItem(at: root)
    }

    private func setPermissions(_ permissions: Int, of folder: String) throws {
        let path = root.appendingPathComponent(folder).path
        guard FileManager.default.fileExists(atPath: path) else { return }
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: path)
    }

    private func listing(leaving: Set<String> = []) throws -> LibraryFolderListing {
        let base = root.resolvingSymlinksInPath().path
        var counts: [Int] = []
        let listing = try XCTUnwrap(LibraryFolderListing(
            of: root, leaving: leaving,
            relativePath: { String($0.resolvingSymlinksInPath().path.dropFirst(base.count + 1)) },
            found: { counts.append($0) }
        ))
        XCTAssertEqual(counts, Array(1...listing.songs.count))
        return listing
    }

    func testASongThatIsGoneIsMissingAndOneOnItsWayOutIsNotTheFolders() throws {
        let known: Set = ["1.flac", "Band/2.flac", "Band/Deep/3.flac", "Else/4.flac", "Else/6.flac"]
        let listing = try listing(leaving: ["1.flac"])
        XCTAssertEqual(listing.songs, ["Band/2.flac", "Band/Deep/3.flac", "Else/4.flac"])
        XCTAssertEqual(listing.pictures, ["Else": ["cover.jpg"]])
        XCTAssertEqual(listing.missing(from: known), ["1.flac", "Else/6.flac"])
        XCTAssertTrue(listing.unread.isEmpty)
    }

    func testTheSongsOfAFolderThatCannotBeReadAreNotMissing() throws {
        let known = try listing().songs
        try setPermissions(0, of: "Band")
        try FileManager.default.removeItem(at: root.appendingPathComponent("Else"))
        let listing = try listing()
        XCTAssertEqual(listing.songs, ["1.flac"])
        XCTAssertEqual(listing.missing(from: known), ["Else/4.flac"])
        XCTAssertEqual(
            listing.unread.summary(kept: 2), "Couldn't read Band: Permission denied. The 2 songs the library has in it stay."
        )
        try setPermissions(0o755, of: "Band")
        try FileManager.default.removeItem(at: root.appendingPathComponent("Band"))
        XCTAssertEqual(try self.listing().missing(from: known), ["Band/2.flac", "Band/Deep/3.flac", "Else/4.flac"])
    }

    func testAFolderThatIsNotThereLosesNothing() throws {
        let known = try listing().songs
        let missing = try XCTUnwrap(LibraryFolderListing(
            of: root.appendingPathComponent("Away"), leaving: [], relativePath: { _ in "" }, found: { _ in }
        ))
        XCTAssertTrue(missing.songs.isEmpty && missing.missing(from: known).isEmpty)
    }
}
