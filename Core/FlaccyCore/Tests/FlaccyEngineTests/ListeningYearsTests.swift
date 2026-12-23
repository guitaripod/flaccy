import FlaccyCore
import GRDB
import XCTest
@testable import FlaccyEngine

/// The years listening is counted in, as the Year in Music menu lists them.
final class ListeningYearsTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-years-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func calendar(_ identifier: Calendar.Identifier, _ zone: String) throws -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
        return calendar
    }

    private func play(at moment: String) throws {
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: moment), moment)
        try db.insertScrobbles([ScrobbleRecord(
            trackTitle: "Lantern Street", artist: "Meridian Wolde", albumTitle: "Low Tide", timestamp: date, duration: 200, submitted: true
        )])
    }

    func testYearsAreThoseOfThePhonesOwnCalendarNewestFirst() throws {
        try play(at: "2024-03-02T12:00:00Z")
        try play(at: "2026-01-05T12:00:00Z")
        try play(at: "2026-12-20T12:00:00Z")
        XCTAssertEqual(try db.scrobbleYears(calendar: calendar(.gregorian, "UTC")), [2026, 2024])
        XCTAssertEqual(try db.scrobbleYears(calendar: calendar(.buddhist, "Asia/Bangkok")), [2569, 2567])
        XCTAssertEqual(try db.scrobbleYears(calendar: calendar(.islamicUmmAlQura, "Asia/Riyadh")), [1448, 1447, 1445])
    }

    func testEveryYearInTheListHoldsAPlayCountedInTheSameCalendar() throws {
        let moments = ["2023-07-19T01:00:00Z", "2024-07-06T22:00:00Z", "2025-06-26T21:30:00Z", "2026-06-16T09:00:00Z", "2026-12-23T09:00:00Z"]
        for moment in moments { try play(at: moment) }
        let plays = try db.fetchAllScrobbleRows().map(\.timestamp)
        for (identifier, zone) in [(Calendar.Identifier.buddhist, "Asia/Bangkok"), (.islamicUmmAlQura, "Asia/Riyadh"), (.gregorian, "Pacific/Honolulu")] {
            let calendar = try calendar(identifier, zone)
            let counted = Set(plays.map { calendar.component(.year, from: $0) })
            XCTAssertEqual(try db.scrobbleYears(calendar: calendar), counted.sorted(by: >), "\(identifier)")
        }
    }

    func testNewYearsEveBelongsToTheYearOfThePhonesClock() throws {
        try play(at: "2026-01-01T03:30:00Z")
        XCTAssertEqual(try db.scrobbleYears(calendar: calendar(.gregorian, "America/New_York")), [2025])
        XCTAssertEqual(try db.scrobbleYears(calendar: calendar(.gregorian, "Europe/Helsinki")), [2026])
    }

    func testUndatedAndSuppressedPlaysNameNoYear() throws {
        XCTAssertEqual(try db.scrobbleYears(calendar: calendar(.gregorian, "UTC")), [])
        try play(at: "1999-05-05T12:00:00Z")
        try play(at: "2022-05-05T12:00:00Z")
        XCTAssertEqual(try db.scrobbleYears(calendar: calendar(.gregorian, "UTC")), [2022])
        try db.dbQueue.write { try $0.execute(sql: "UPDATE scrobbles SET suppressed = 1") }
        XCTAssertEqual(try db.scrobbleYears(calendar: calendar(.gregorian, "UTC")), [])
    }
}
