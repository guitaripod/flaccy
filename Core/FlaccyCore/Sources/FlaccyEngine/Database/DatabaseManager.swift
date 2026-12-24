import Foundation
import MidgarCore
import FlaccyCore
import GRDB
import os

public final class DatabaseManager: Sendable {

    /// The library, which the app opens through `openLibrary()` before anything uses it. There is nothing the app could do
    /// without one, so what reaches this while the library cannot be opened ends the app.
    public static let shared: DatabaseManager = {
        do {
            return try openLibrary()
        } catch {
            fatalError("Failed to open the library database, left as it was: \(error)")
        }
    }()

    private static let library = OSAllocatedUnfairLock<DatabaseManager?>(initialState: nil)

    let dbQueue: DatabaseQueue
    let scrobbleRevisionCounter = RevisionCounter()

    /// Whether a Flaccy Server is configured, read by every write path that records for sync.
    public let serverSyncGate: ServerSyncGate

    /// Rows stamped before this instant are "undated": an old scrobbler bug left
    /// imported histories with plays at 1970-01-01. They still count toward
    /// totals and top lists, but placing them on a calendar, a clock or a
    /// streak would stretch every one of those across fifty years of nothing.
    public static let firstDatedScrobble = Date(timeIntervalSince1970: 1_009_843_200)

    /// Opens the library, once for the life of the app. A library that cannot be opened stays as it was and this throws why,
    /// so that the app can tell the person and try again once there is room.
    @discardableResult
    public static func openLibrary() throws -> DatabaseManager {
        try library.withLock { library in
            if let library { return library }
            let opened = try openLibraryFile()
            library = opened
            return opened
        }
    }

    private static func openLibraryFile() throws -> DatabaseManager {
        let file = libraryFile
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let manager = DatabaseManager(try openOrRecover(at: file.path))
        MidgarLog.info("Database initialized at \(file.path)", category: .database)
        return manager
    }

    private static var libraryFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("flaccy/library.sqlite")
    }

    /// Whether the system keeps the library's file from the app, as it does before the first unlock after a restart.
    public static var isLibraryHeldBack: Bool { isHeldBack(fileAt: libraryFile.path) }

    /// Only opening a file says whether it is held back, since its permissions read the same then. One that is not there
    /// is not.
    static func isHeldBack(fileAt path: String) -> Bool {
        let file = Darwin.open(path, O_RDONLY)
        guard file < 0 else {
            Darwin.close(file)
            return false
        }
        return errno != ENOENT
    }

    private init(_ queue: DatabaseQueue, clock: @escaping @Sendable () -> Int64 = ServerSyncGate.systemClock) {
        dbQueue = queue
        let state = Self.serverSyncState(queue)
        serverSyncGate = ServerSyncGate(configured: state.configured, recording: state.recording, clock: clock)
    }

    /// Opens the library at `path`, moving the file aside and starting a fresh
    /// one only when SQLite says the file itself is damaged.
    ///
    /// Any other failure is thrown with the file untouched: a launch before the
    /// first unlock that data protection refuses, a full disk, a permission, a
    /// migration that failed. Each of those goes away on its own or with an
    /// update, and recreating there handed the person an empty library with
    /// their history moved out of reach.
    static func openOrRecover(at path: String) throws -> DatabaseQueue {
        do {
            return try openDatabase(at: path)
        } catch {
            guard isDamaged(error) else { throw error }
            MidgarLog.error("Database is damaged, moving it aside: \(error.localizedDescription)", category: .database)
            moveCorruptDatabaseAside(at: path)
            return try openDatabase(at: path)
        }
    }

    /// Whether `error` says the file is not a usable database, as opposed to
    /// one that could not be reached or written just now.
    static func isDamaged(_ error: Error) -> Bool {
        guard let error = error as? DatabaseError else { return false }
        return error.resultCode == .SQLITE_CORRUPT || error.resultCode == .SQLITE_NOTADB
    }

    /// Opens a database at an arbitrary path, for tests that need to watch the
    /// real migrator run against a fixture instead of the app's own library.
    /// Nothing in the app uses it: the app has exactly one database, `shared`.
    public convenience init(path: String, clock: @escaping @Sendable () -> Int64 = ServerSyncGate.systemClock) throws {
        self.init(try Self.openDatabase(at: path), clock: clock)
    }

    private static func serverSyncState(_ queue: DatabaseQueue) -> (configured: Bool, recording: Bool) {
        let state = try? queue.read { (try SyncMeta.isConfigured($0), try SyncMeta.get($0, SyncMeta.recording) != nil) }
        return state ?? (false, false)
    }

    /// Writes a consistent copy of the whole library to `url`, taken while the app keeps using it.
    public func writeSnapshot(to url: URL) throws {
        let destination = try DatabaseQueue(path: url.path)
        try dbQueue.backup(to: destination)
    }

    /// Something else may be reading the file, a backup or a look at it from outside. A write that did not wait for it
    /// was lost without a word: a song that had just arrived was no longer a download at the next launch.
    private static let longestWaitForAnotherReader: TimeInterval = 5

    /// Opens the SQLite database and runs all migrations, throwing instead of crashing
    /// so `openOrRecover(at:)` can tell a damaged file from one it cannot reach.
    static func openDatabase(at path: String) throws -> DatabaseQueue {
        var configuration = Configuration()
        configuration.prepareDatabase { db in db.add(function: enrichmentKeyNormalizer) }
        configuration.busyMode = .timeout(longestWaitForAnotherReader)
        let queue = try DatabaseQueue(path: path, configuration: configuration)
        try migrator().migrate(queue)
        return queue
    }

    /// The key normalizer every enrichment statement calls, installed on each
    /// connection before the migrator runs so the v10 seeds get it too.
    ///
    /// SQLite's own `lower()` folds ASCII only and its `trim()` strips spaces
    /// only, so an album titled "Ágætis byrjun" would be keyed one way by the
    /// queue and another by `EnrichmentKey`, which reads and writes the row —
    /// and the orphan sweep would delete the state on every sync that removes a
    /// file. `pure` maps to SQLITE_DETERMINISTIC, so the index seek on
    /// `enrichmentState(scope, key)` survives.
    static let enrichmentKeyNormalizer = DatabaseFunction(
        EnrichmentKey.sqlFunctionName, argumentCount: 1, pure: true
    ) { arguments in
        guard let value = String.fromDatabaseValue(arguments[0]) else { return nil }
        return EnrichmentKey.normalize(value)
    }

    private static func moveCorruptDatabaseAside(at path: String) {
        let fm = FileManager.default
        let timestamp = Int(Date().timeIntervalSince1970)
        for suffix in ["", "-wal", "-shm"] {
            let source = path + suffix
            guard fm.fileExists(atPath: source) else { continue }
            let destination = path + ".corrupt-\(timestamp)" + suffix
            do {
                try fm.moveItem(atPath: source, toPath: destination)
            } catch {
                try? fm.removeItem(atPath: source)
            }
        }
    }

}

/// A counter several threads can bump and read, used to version caches built
/// from a table the database owns.
final class RevisionCounter: @unchecked Sendable {

    private let lock = NSLock()
    private var count = 0

    public var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    public func bump() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}
