import Darwin
import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Asks the songs that came into the library before their year and genres were kept what their own tags state, each once. Mirrors
/// `ask_known_songs` in `linux/library/src/song_details.rs`, and records what it is reading as a scan does, so a file that stops
/// the app stops it twice at most.
nonisolated struct SongDetailsPass: Sendable {

    /// How a song took the question.
    private enum Answer: Sendable {
        case states(SongDetails)
        /// The file is gone, or would have to be downloaded first. A later pass asks it.
        case isNotHere
        case isLate
    }

    /// What the pass has heard and not written down yet.
    private struct Hearing {

        private(set) var songs: [String: SongDetails] = [:]
        private(set) var stating = 0
        private(set) var written = 0
        private var late: [String] = []

        /// Eight files in a row without an answer are not to blame themselves: the volume they are on has gone away.
        var isVolumeSilent: Bool { late.count >= SongDetailsPass.readers }

        mutating func hear(_ answer: Answer, from path: String) {
            switch answer {
            case .isNotHere: return
            case .isLate: late.append(path)
            case .states(let details):
                songs[path] = details
                if details != SongDetails() { stating += 1 }
                giveUpOnTheLate()
            }
        }

        /// Takes the songs that did not answer in time for ones that name nothing.
        mutating func giveUpOnTheLate() {
            for path in late { songs[path] = SongDetails() }
            late.removeAll()
        }

        mutating func noteWritten() {
            written += songs.count
            songs.removeAll(keepingCapacity: true)
        }
    }

    private static let readers = 8

    /// How many songs are read before their details are written, so a pass that is cut short goes on where it stopped.
    private static let batchSize = 200

    let database: DatabaseManager
    let root: URL
    var records = ScanJournal.home
    var readLimit: Duration = .seconds(20)
    var read: @Sendable (URL) async -> SongDetails? = { await AudioMetadataReader.details(of: $0) }

    /// Answers how many songs state a year or a genre.
    @concurrent
    func run() async -> Int {
        let unasked: [String]
        do {
            unasked = try database.pathsWithoutDetails()
        } catch {
            MidgarLog.error("The songs whose year and genres are not read could not be listed: \(error.localizedDescription)", category: .database)
            return 0
        }
        guard !unasked.isEmpty else { return 0 }

        let journal = ScanJournal(.details, paths: Set(unasked), in: records)
        defer { journal.close() }
        var hearing = Hearing()
        for path in unasked where journal.quarantined.contains(path) { hearing.hear(.states(SongDetails()), from: path) }
        let open = unasked.filter { !journal.quarantined.contains($0) }
        for path in open where journal.replay.suspects.contains(path) && !Task.isCancelled {
            hearing.hear(await ask(path, mark: ScanJournalReplay.aloneMark, in: journal), from: path)
        }

        var canWrite = true
        await withTaskGroup(of: (String, Answer).self) { group in
            var pending = open.lazy.filter { !journal.replay.suspects.contains($0) }.makeIterator()
            func addNext() {
                guard canWrite, !Task.isCancelled, !hearing.isVolumeSilent, let path = pending.next() else { return }
                group.addTask(priority: .utility) { (path, await ask(path, mark: ScanJournalReplay.readingMark, in: journal)) }
            }
            for _ in 0..<Self.readers { addNext() }
            for await (path, answer) in group {
                hearing.hear(answer, from: path)
                if canWrite, hearing.songs.count >= Self.batchSize { canWrite = keep(&hearing) }
                addNext()
            }
        }
        if !hearing.isVolumeSilent, !Task.isCancelled { hearing.giveUpOnTheLate() }
        if canWrite { _ = keep(&hearing) }
        MidgarLog.info(
            "Read the tags of \(hearing.written) known songs for their year and genres: \(hearing.stating) state one, \(unasked.count - hearing.written) left for later",
            category: .content
        )
        return hearing.stating
    }

    private func ask(_ path: String, mark: Character, in journal: ScanJournal) async -> Answer {
        let file = root.appendingPathComponent(path, isDirectory: false)
        guard Self.isHere(file) else { return .isNotHere }
        journal.note(mark, path)
        defer { journal.note(ScanJournalReplay.doneMark, path) }
        guard let answer = await Deadline.value(within: readLimit, { await read(file) }) else { return .isLate }
        if let answer { return .states(answer) }
        return Self.isHere(file) ? .states(SongDetails()) : .isNotHere
    }

    /// Whether the file is on this disk. One that iCloud Drive made room for is only named here, and reading it would download it.
    private static func isHere(_ file: URL) -> Bool {
        var facts = stat()
        guard stat(file.path, &facts) == 0, facts.st_mode & S_IFMT == S_IFREG else { return false }
        return facts.st_flags & UInt32(SF_DATALESS) == 0
    }

    private func keep(_ hearing: inout Hearing) -> Bool {
        do {
            try database.keepSongDetails(hearing.songs)
            hearing.noteWritten()
            return true
        } catch {
            MidgarLog.error("The year and genres of songs could not be kept: \(error.localizedDescription)", category: .database)
            return false
        }
    }
}
