import FlaccyCore
import Foundation
import MidgarCore

/// The running record of which files a pass over the library is reading, kept
/// beside the database so the launch after a crash can tell which file stopped
/// the app (`ScanJournalReplay` reads it), and the files that did, which are
/// filed by their names instead of being read again until they are replaced.
///
/// A crash inside a system decoder cannot be caught the way the Rust scanner
/// catches a panicking file, so without this one malformed file would stop
/// every launch at the same point of the first scan. Writes are appends with
/// no sync: the page cache outlives a crashed process.
nonisolated final class ScanJournal: @unchecked Sendable {

    /// The passes that read many files at once, by the name of the record each keeps.
    enum Pass: String {
        /// The scan, which knows every file on disk.
        case scan = "scan-journal.log"
        /// The question to songs already in the library about their year and genres.
        case details = "details-journal.log"
        /// The look for newer versions of songs already in the library.
        case revisions = "revisions-journal.log"
    }

    /// The size and the date a file had when it went into the quarantine, neither for one that was put there before they were
    /// noted.
    private struct Held: Codable, Equatable {
        var size: Int64?
        var modified: Int64?

        init(_ signature: FileSignature?) {
            size = signature?.size
            modified = signature?.modifiedMilliseconds
        }
    }

    /// Where the records lie: beside the database.
    static let home = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("flaccy", isDirectory: true)

    let replay: ScanJournalReplay
    let quarantined: Set<String>

    private let lock = NSLock()
    private let journalURL: URL
    private var handle: FileHandle?

    /// Reads what the last run of `pass` over `paths`, which lie under `root`,
    /// left, moves the files that crashed it alone into the quarantine, then
    /// starts this run's journal. A scan also drops the quarantined files that are
    /// no longer on disk, so a file put back later gets a fresh read.
    init(_ pass: Pass, paths: Set<String>, under root: URL = LibraryPaths.root, in home: URL = ScanJournal.home) {
        journalURL = home.appendingPathComponent(pass.rawValue)
        let left = (try? String(contentsOf: journalURL, encoding: .utf8)) ?? ""
        let replay = ScanJournalReplay(journal: left)
        let crashed = replay.crashedAlone.intersection(paths)
        self.replay = replay
        quarantined = Self.quarantineLock.withLock {
            let held = Self.quarantine(in: home)
            var kept = held
            for path in crashed { kept[path] = Self.held(path, under: root) }
            if pass == .scan { kept = kept.filter { paths.contains($0.key) } }
            if kept != held { Self.write(kept, in: home) }
            return Set(kept.keys)
        }
        for path in crashed {
            MidgarLog.error("The app stopped while reading \(path) on its own; not opening it again until it is replaced", category: .content)
        }
        if !replay.suspects.isEmpty {
            MidgarLog.notice("The app stopped with \(replay.suspects.count) files being read; reading them one at a time", category: .content)
        }
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: journalURL.path, contents: nil)
        handle = try? FileHandle(forWritingTo: journalURL)
    }

    func note(_ mark: Character, _ path: String) {
        let line = Data(ScanJournalReplay.line(mark, path: path).utf8)
        lock.withLock { try? handle?.write(contentsOf: line) }
    }

    /// The pass finished: nothing it began can be blamed on the next launch.
    func close() {
        lock.withLock {
            try? handle?.close()
            handle = nil
        }
        try? FileManager.default.removeItem(at: journalURL)
    }

    /// Files that go by their names because reading them stopped the app, which
    /// nothing that reads the library on its own may open again.
    static func quarantinedPaths(in home: URL = ScanJournal.home) -> Set<String> {
        Set(quarantine(in: home).keys)
    }

    /// Whether `file` is a song of the library that goes by its name.
    static func isQuarantined(_ file: URL) -> Bool {
        quarantinedPaths().contains(LibraryPaths.relativePath(of: file))
    }

    /// Lets go of the files under `root` that were replaced since they went into the quarantine, once `forget` has let go of what
    /// the library took them for. One that was put there before its size and date were noted is known by those it has now.
    static func releaseReplacedFiles(
        under root: URL, in home: URL = ScanJournal.home, _ forget: (Set<String>) throws -> Void
    ) rethrows {
        try quarantineLock.withLock {
            let held = quarantine(in: home)
            var kept = held
            for (path, file) in held {
                let now = Self.held(path, under: root)
                guard now != file, now.size != nil else { continue }
                kept[path] = file.size == nil ? now : nil
            }
            let replaced = Set(held.keys).subtracting(kept.keys)
            if !replaced.isEmpty { try forget(replaced) }
            if kept != held { write(kept, in: home) }
        }
    }

    private static let quarantineLock = NSLock()

    private static func held(_ path: String, under root: URL) -> Held {
        Held(AudioFingerprinter.signature(of: root.appendingPathComponent(path, isDirectory: false)))
    }

    /// The files in the quarantine by path, which versions before 2.4.1 kept as a list of paths alone.
    private static func quarantine(in home: URL) -> [String: Held] {
        guard let data = try? Data(contentsOf: quarantineURL(in: home)) else { return [:] }
        if let held = try? JSONDecoder().decode([String: Held].self, from: data) { return held }
        let paths = (try? JSONDecoder().decode([String].self, from: data)) ?? []
        return Dictionary(paths.map { ($0, Held(nil)) }, uniquingKeysWith: { first, _ in first })
    }

    private static func write(_ held: [String: Held], in home: URL) {
        guard !held.isEmpty else {
            try? FileManager.default.removeItem(at: quarantineURL(in: home))
            return
        }
        guard let data = try? JSONEncoder().encode(held) else { return }
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try? data.write(to: quarantineURL(in: home), options: .atomic)
    }

    private static func quarantineURL(in home: URL) -> URL {
        home.appendingPathComponent("scan-quarantine.json")
    }
}
