import FlaccyCore
import Foundation
import XCTest

@testable import FlaccyEngine

final class SyncedSettingsSyncTests: XCTestCase {

    private let soundCheck = SyncedSettings.soundCheck

    func testSoundCheckTurnedOnOneDeviceReachesTheOtherAndIsNotSentBack() async throws {
        let server = FakeFlaccyServer()
        let author = try makeDevice(server)
        let reader = try makeDevice(server)
        server.newCode("SECOND")
        _ = try await author.connect()
        _ = try await reader.connect(code: "SECOND")
        assertUpToDate(await author.settle())
        assertUpToDate(await reader.settle())

        try author.database.recordSyncedSetting(key: soundCheck, value: .bool(true))
        XCTAssertEqual(try author.pendingNames(), ["scalar.set"])
        assertUpToDate(await author.settle())
        assertUpToDate(await reader.settle())
        XCTAssertEqual(reader.sink.last(soundCheck), .bool(true))
        XCTAssertTrue(try reader.pendingNames().isEmpty, "a setting that arrived is not sent back")

        try reader.database.recordSyncedSetting(key: soundCheck, value: .bool(false))
        assertUpToDate(await reader.settle())
        assertUpToDate(await author.settle())
        XCTAssertEqual(author.sink.last(soundCheck), .bool(false))
    }

    func testSoundCheckOnBeforeLinkingReachesANewDeviceButNeverBeatsAChangeMadeSince() async throws {
        let server = FakeFlaccyServer()
        let first = try makeDevice(server)
        let second = try makeDevice(server)
        let third = try makeDevice(server)
        server.newCode("SECOND")
        server.newCode("THIRD")
        first.sink.offered = [soundCheck: .bool(true)]
        _ = try await first.connect()
        assertUpToDate(await first.settle())
        _ = try await second.connect(code: "SECOND")
        assertUpToDate(await second.settle())
        XCTAssertEqual(second.sink.last(soundCheck), .bool(true), "the setting from before the link reaches a new device")

        try second.database.recordSyncedSetting(key: soundCheck, value: .bool(false))
        assertUpToDate(await second.settle())
        third.sink.offered = [soundCheck: .bool(true)]
        _ = try await third.connect(code: "THIRD")
        assertUpToDate(await third.settle())
        assertUpToDate(await third.settle())
        XCTAssertEqual(third.sink.last(soundCheck), .bool(false), "a change made since beats a setting offered at a link")
        assertUpToDate(await first.settle())
        XCTAssertEqual(first.sink.last(soundCheck), .bool(false))

        assertUpToDate(await first.settle())
        XCTAssertTrue(try first.pendingNames().isEmpty, "a link offers its settings once")
    }
}
