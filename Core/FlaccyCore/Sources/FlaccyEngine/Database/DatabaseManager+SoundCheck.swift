import FlaccyCore
import Foundation
import GRDB

/// One file's measured loudness, with the size and modification time it was
/// measured at so a rewritten file is measured again.
public struct SoundCheckMeasurement: Equatable, Sendable {
    public var sizeBytes: Int64
    public var modifiedMs: Int64
    public var lufs: Double?
    public var peak: Double

    public init(sizeBytes: Int64, modifiedMs: Int64, lufs: Double?, peak: Double) {
        self.sizeBytes = sizeBytes
        self.modifiedMs = modifiedMs
        self.lufs = lufs
        self.peak = peak
    }

    /// The modification time a measurement taken by a Flaccy Server carries, which no file on this device has.
    public static let serverStamp: Int64 = -1

    /// A song's loudness as its server measured it, filed against the song's size there.
    public static func fromServer(sizeBytes: Int64, lufs: Double, peak: Double) -> SoundCheckMeasurement {
        SoundCheckMeasurement(sizeBytes: sizeBytes, modifiedMs: serverStamp, lufs: lufs, peak: peak)
    }

    /// Whether a server measured this, rather than this device.
    public var isFromServer: Bool {
        modifiedMs == Self.serverStamp
    }

    /// The Sound Check level this measurement gives its song.
    public var tenths: Int {
        SoundCheck.tenths(lufs: lufs, peak: peak)
    }

    /// True while the file on disk is still the one measured.
    public func matches(sizeBytes: Int64, modifiedMs: Int64) -> Bool {
        self.sizeBytes == sizeBytes && self.modifiedMs == modifiedMs
    }
}

extension DatabaseManager {

    /// Every file's measured loudness, by file key (the path relative to the library folder).
    public func soundCheckMeasurements() throws -> [String: SoundCheckMeasurement] {
        try dbQueue.read { db in
            var measured: [String: SoundCheckMeasurement] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT fileKey, sizeBytes, modifiedMs, lufs, peak FROM soundCheck") {
                measured[row["fileKey"]] = SoundCheckMeasurement(
                    sizeBytes: row["sizeBytes"],
                    modifiedMs: row["modifiedMs"],
                    lufs: row["lufs"],
                    peak: row["peak"]
                )
            }
            return measured
        }
    }

    /// Keeps a file's measured loudness, replacing an older measurement of it.
    public func recordSoundCheck(fileKey: String, measurement: SoundCheckMeasurement) throws {
        try dbQueue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO soundCheck (fileKey, sizeBytes, modifiedMs, lufs, peak) VALUES (?, ?, ?, ?, ?)
                    ON CONFLICT(fileKey) DO UPDATE SET sizeBytes = excluded.sizeBytes, modifiedMs = excluded.modifiedMs,
                        lufs = excluded.lufs, peak = excluded.peak
                    """,
                arguments: [fileKey, measurement.sizeBytes, measurement.modifiedMs, measurement.lufs, measurement.peak]
            )
        }
    }

    /// Files the loudness servers measured, in one transaction, where this device has no measurement of its own; a
    /// measurement this device took is never replaced. Answers the ones that were new or changed.
    @discardableResult
    public func adoptServerSoundChecks(_ measured: [String: SoundCheckMeasurement]) throws -> [String: SoundCheckMeasurement] {
        guard !measured.isEmpty else { return [:] }
        return try dbQueue.write { db in
            var known: [String: SoundCheckMeasurement] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT fileKey, sizeBytes, modifiedMs, lufs, peak FROM soundCheck") {
                known[row["fileKey"]] = SoundCheckMeasurement(
                    sizeBytes: row["sizeBytes"],
                    modifiedMs: row["modifiedMs"],
                    lufs: row["lufs"],
                    peak: row["peak"]
                )
            }
            var adopted: [String: SoundCheckMeasurement] = [:]
            let statement = try db.makeStatement(sql: """
                INSERT INTO soundCheck (fileKey, sizeBytes, modifiedMs, lufs, peak) VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(fileKey) DO UPDATE SET sizeBytes = excluded.sizeBytes, modifiedMs = excluded.modifiedMs,
                    lufs = excluded.lufs, peak = excluded.peak
                """)
            for (key, measurement) in measured {
                if let existing = known[key], !existing.isFromServer || existing == measurement { continue }
                try statement.execute(arguments: [key, measurement.sizeBytes, measurement.modifiedMs, measurement.lufs, measurement.peak])
                adopted[key] = measurement
            }
            return adopted
        }
    }

    /// Forgets every measurement, so the next sweep measures the library afresh.
    public func forgetSoundCheck() throws {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM soundCheck")
        }
    }
}
