import FlaccyCore
import Foundation
import MidgarCore

/// The running record of which files a pass over the library is reading, kept
/// beside the database so the launch after a crash can tell which file stopped
/// the app (`ScanJournalReplay` reads it), and the files that did, which are
/// filed by their names instead of being read again.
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
    }

    /// Where the records lie: beside the database.
    static let home = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("flaccy", isDirectory: true)

    let replay: ScanJournalReplay
    let quarantined: Set<String>

    private let lock = NSLock()
    private let journalURL: URL
    private var handle: FileHandle?

    /// Reads what the last run of `pass` over `paths` left, moves the files that
    /// crashed it alone into the quarantine, then starts this run's journal. A
    /// scan also drops the quarantined files that are no longer on disk, so a
    /// file put back later gets a fresh read.
    init(_ pass: Pass, paths: Set<String>, in home: URL = ScanJournal.home) {
        journalURL = home.appendingPathComponent(pass.rawValue)
        let left = (try? String(contentsOf: journalURL, encoding: .utf8)) ?? ""
        let replay = ScanJournalReplay(journal: left)
        let crashed = replay.crashedAlone.intersection(paths)
        self.replay = replay
        quarantined = Self.quarantineLock.withLock {
            let held = Self.quarantinedPaths(in: home)
            let known = held.union(crashed)
            let kept = pass == .scan ? known.intersection(paths) : known
            if kept != held { Self.writeQuarantine(kept, in: home) }
            return kept
        }
        for path in crashed {
            MidgarLog.error("The app stopped while reading \(path) on its own; going by its name from now on", category: .content)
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
        guard let data = try? Data(contentsOf: quarantine(in: home)),
              let paths = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return Set(paths)
    }

    private static let quarantineLock = NSLock()

    private static func writeQuarantine(_ paths: Set<String>, in home: URL) {
        guard !paths.isEmpty else {
            try? FileManager.default.removeItem(at: quarantine(in: home))
            return
        }
        guard let data = try? JSONEncoder().encode(paths.sorted()) else { return }
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try? data.write(to: quarantine(in: home), options: .atomic)
    }

    private static func quarantine(in home: URL) -> URL {
        home.appendingPathComponent("scan-quarantine.json")
    }
}
