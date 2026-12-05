import FlaccyCore
import XCTest
@testable import FlaccyEngine

final class SoundCheckDatabaseTests: XCTestCase {

    private var directory: URL!
    private var db: DatabaseManager!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-soundcheck-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: directory)
    }

    func testAMeasurementIsKeptAndAReMeasurementReplacesIt() throws {
        let first = SoundCheckMeasurement(sizeBytes: 100, modifiedMs: 1, lufs: -9.5, peak: 0.99)
        try db.recordSoundCheck(fileKey: "A/B/01 Song.flac", measurement: first)
        XCTAssertEqual(try db.soundCheckMeasurements(), ["A/B/01 Song.flac": first])
        XCTAssertEqual(first.tenths, -65)

        let rewritten = SoundCheckMeasurement(sizeBytes: 120, modifiedMs: 2, lufs: nil, peak: 0)
        try db.recordSoundCheck(fileKey: "A/B/01 Song.flac", measurement: rewritten)
        let stored = try XCTUnwrap(db.soundCheckMeasurements()["A/B/01 Song.flac"])
        XCTAssertEqual(stored, rewritten)
        XCTAssertEqual(stored.tenths, 0)
        XCTAssertTrue(stored.matches(sizeBytes: 120, modifiedMs: 2))
        XCTAssertFalse(stored.matches(sizeBytes: 120, modifiedMs: 3))
    }

    func testForgettingClearsEveryMeasurement() throws {
        try db.recordSoundCheck(fileKey: "x.flac", measurement: SoundCheckMeasurement(sizeBytes: 1, modifiedMs: 1, lufs: -14, peak: 1))
        try db.forgetSoundCheck()
        XCTAssertTrue(try db.soundCheckMeasurements().isEmpty)
    }

    func testServerLoudnessFillsGapsAndNeverReplacesThisDevicesOwnMeasurement() throws {
        let own = SoundCheckMeasurement(sizeBytes: 10, modifiedMs: 5, lufs: -12, peak: 0.9)
        try db.recordSoundCheck(fileKey: "flaccy-remote://srv/s1", measurement: own)
        let fromServer = SoundCheckMeasurement.fromServer(sizeBytes: 10, lufs: -13.06, peak: 0.525)
        XCTAssertTrue(fromServer.isFromServer)
        XCTAssertFalse(own.isFromServer)

        let adopted = try db.adoptServerSoundChecks([
            "flaccy-remote://srv/s1": fromServer,
            "flaccy-remote://srv/s2": fromServer,
        ])
        XCTAssertEqual(adopted, ["flaccy-remote://srv/s2": fromServer])
        XCTAssertEqual(try db.soundCheckMeasurements()["flaccy-remote://srv/s1"], own)

        XCTAssertTrue(try db.adoptServerSoundChecks(["flaccy-remote://srv/s2": fromServer]).isEmpty)
        let remeasured = SoundCheckMeasurement.fromServer(sizeBytes: 11, lufs: -9, peak: 1)
        XCTAssertEqual(try db.adoptServerSoundChecks(["flaccy-remote://srv/s2": remeasured]), ["flaccy-remote://srv/s2": remeasured])
        XCTAssertEqual(try db.soundCheckMeasurements()["flaccy-remote://srv/s2"], remeasured)
    }
}
