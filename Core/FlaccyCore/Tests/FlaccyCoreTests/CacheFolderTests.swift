import XCTest
@testable import FlaccyCore

/// The Rust twin proves the same rules in `linux/library/src/disk_cache.rs`.
final class CacheFolderTests: XCTestCase {

    private let day: TimeInterval = 24 * 60 * 60
    private var url = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("CacheFolder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: url)
    }

    private func put(_ name: String, bytes: Int, unusedFor: TimeInterval) throws {
        let file = url.appendingPathComponent(name)
        try Data(count: bytes).write(to: file)
        try date(file, Date().addingTimeInterval(-unusedFor))
    }

    private func date(_ file: URL, _ modified: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
    }

    private func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }

    func testWhatNobodyUsedForTooLongGoes() throws {
        let folder = CacheFolder(url, maxDays: 90, maxBytes: 1_000)
        try put("old", bytes: 10, unusedFor: day * 91)
        try put("recent", bytes: 10, unusedFor: day * 89)
        XCTAssertEqual(folder.prune(), CacheFolder.Pruned(files: 1, bytes: 10))
        XCTAssertEqual(try names(), ["recent"])
        XCTAssertEqual(folder.prune(), CacheFolder.Pruned())
    }

    func testOverItsSizeAFolderLosesWhatWasUsedLongestAgo() throws {
        try put("a", bytes: 10, unusedFor: day * 4)
        try put("b", bytes: 100, unusedFor: day * 3)
        try put("c", bytes: 100, unusedFor: day * 2)
        try put("d", bytes: 100, unusedFor: day)
        XCTAssertEqual(CacheFolder(url, maxDays: 90, maxBytes: 250).prune(), CacheFolder.Pruned(files: 2, bytes: 110))
        XCTAssertEqual(try names(), ["c", "d"])
    }

    func testAFileJustWrittenStaysWhateverTheSizeSays() throws {
        try put("writing", bytes: 400, unusedFor: 60)
        try put("older", bytes: 40, unusedFor: day)
        _ = CacheFolder(url, maxDays: 90, maxBytes: 50).prune()
        XCTAssertEqual(try names(), ["writing"])
    }

    func testReadingAFileKeepsItFromGrowingOld() throws {
        try put("photo", bytes: 10, unusedFor: day * 89)
        CacheFolder.markUsed(url.appendingPathComponent("photo"))
        CacheFolder.markUsed(url.appendingPathComponent("nothing"))
        _ = CacheFolder(url, maxDays: 90, maxBytes: 1_000).prune(now: Date().addingTimeInterval(day * 30))
        XCTAssertEqual(try names(), ["photo"])
    }

    func testADateFromAClockThatWasWrongIsTheOldestOfAll() throws {
        try put("ahead", bytes: 10, unusedFor: -day * 400)
        try put("today", bytes: 10, unusedFor: 0)
        _ = CacheFolder(url, maxDays: 90, maxBytes: 1_000).prune()
        XCTAssertEqual(try names(), ["today"])
    }

    func testAFolderInsideIsLeftAloneAndAFolderThatIsNotThereIsNoTrouble() throws {
        let inside = url.appendingPathComponent("inside", isDirectory: true)
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try date(inside, Date().addingTimeInterval(-day * 400))
        XCTAssertEqual(CacheFolder(url, maxDays: 30, maxBytes: 0).prune(), CacheFolder.Pruned())
        XCTAssertEqual(try names(), ["inside"])
        XCTAssertEqual(CacheFolder(url.appendingPathComponent("gone"), maxDays: 30, maxBytes: 0).prune(), CacheFolder.Pruned())
    }
}
