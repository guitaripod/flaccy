import FlaccyCore
import Foundation
import GRDB

/// The downloads a person asked for that have not arrived yet, written down so they carry on after the app closes.
extension DatabaseManager {

    /// Writes songs down behind the ones already waiting. A song already there keeps its place.
    public func enqueueDownloads(paths: [String]) throws {
        guard !paths.isEmpty else { return }
        try dbQueue.write { db in
            let add = try db.makeStatement(sql: "INSERT OR IGNORE INTO downloadQueue (fileURL) VALUES (?)")
            for path in paths { try add.execute(arguments: [path]) }
        }
    }

    /// Strikes songs off: they arrived, can never arrive, or are no longer wanted.
    public func dequeueDownloads(paths: [String]) throws {
        guard !paths.isEmpty else { return }
        try dbQueue.write { db in
            let strike = try db.makeStatement(sql: "DELETE FROM downloadQueue WHERE fileURL = ?")
            for path in paths { try strike.execute(arguments: [path]) }
        }
    }

    /// The songs still to download in the order they were asked for, without those that left the library.
    public func fetchQueuedDownloads() throws -> [String] {
        try dbQueue.read { db in
            try String.fetchAll(db, sql: """
                SELECT downloadQueue.fileURL FROM downloadQueue
                JOIN tracks ON tracks.fileURL = downloadQueue.fileURL AND tracks.remoteServer IS NOT NULL
                ORDER BY downloadQueue.position
                """)
        }
    }

    /// What downloading these songs in `quality` is expected to take on the device.
    public func expectedDownloadBytes(of paths: [String], quality: RemoteDownloadQuality) throws -> Int64 {
        try dbQueue.read { db in
            let find = try db.makeStatement(
                sql: "SELECT remoteSize, duration FROM tracks WHERE fileURL = ? AND remoteServer IS NOT NULL"
            )
            return try paths.reduce(into: Int64(0)) { total, path in
                guard let row = try Row.fetchOne(find, arguments: [path]) else { return }
                total += quality.expectedBytes(size: row["remoteSize"], duration: row["duration"])
            }
        }
    }
}
