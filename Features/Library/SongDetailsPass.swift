import Darwin
import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Asks the songs that came into the library before their year and genres were kept what their own tags state, each once. A song
/// that was filed by its name, because its file did not answer the scan in time, is read whole and filed by its tags. Mirrors
/// `ask_known_songs` in `linux/library/src/song_details.rs`, and records what it is reading as a scan does, so a file that stops
/// the app stops it twice at most.
nonisolated struct SongDetailsPass: Sendable {

    /// How a song took the question.
    private enum Answer: Sendable {
        case states(SongDetails)
        /// Everything the file of a song that was filed by its name says.
        case names(TrackMetadataRefresh)
        /// The file is gone, or would have to be downloaded first. A later pass asks it.
        case isNotHere
        /// The disk does not hand the file over. A later pass asks it.
        case isLate
    }

    /// What the pass has heard and not written down yet.
    private struct Hearing {

        private(set) var songs: [String: SongDetails]
        private(set) var refiled: [String: TrackMetadataRefresh] = [:]
        private(set) var heard = 0
        private(set) var stating = 0
        private(set) var renamed = 0
        private var lateInARow = 0

        /// Takes the songs at `closed`, which are not opened, for ones that name nothing.
        init(closed: [String]) {
            songs = Dictionary(uniqueKeysWithValues: closed.map { ($0, SongDetails()) })
        }

        /// Eight files in a row that the disk did not hand over: it has gone away.
        var isDiskSilent: Bool { lateInARow >= SongDetailsPass.readers }

        /// A song read whole brings its cover along, so only a few of those wait to be written.
        var isFull: Bool { songs.count >= SongDetailsPass.batchSize || refiled.count >= SongDetailsPass.readers }

        mutating func hear(_ answer: Answer, from path: String) {
            switch answer {
            case .isNotHere:
                return
            case .isLate:
                lateInARow += 1
                return
            case .states(let details):
                songs[path] = details
                if details != SongDetails() { stating += 1 }
            case .names(let refresh):
                refiled[path] = refresh
                renamed += 1
            }
            heard += 1
            lateInARow = 0
        }

        mutating func noteWritten() {
            songs.removeAll(keepingCapacity: true)
            refiled.removeAll()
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
    var handsOver: @Sendable (URL) async -> Bool = { await SongDetailsPass.diskHandsOver($0) }

    /// Answers of how many songs the library now knows more.
    @concurrent
    func run() async -> Int {
        let unasked = unaskedSongs()
        guard !unasked.isEmpty else { return 0 }

        let journal = ScanJournal(.details, paths: Set(unasked.map(\.path)), under: root, in: records)
        defer { journal.close() }
        let open = unasked.filter { !journal.quarantined.contains($0.path) }
        var hearing = Hearing(closed: unasked.map(\.path).filter(journal.quarantined.contains))
        for song in open where journal.replay.suspects.contains(song.path) && !Task.isCancelled {
            hearing.hear(await ask(song, mark: ScanJournalReplay.aloneMark, in: journal), from: song.path)
        }

        var canWrite = true
        await withTaskGroup(of: (String, Answer).self) { group in
            var pending = open.lazy.filter { !journal.replay.suspects.contains($0.path) }.makeIterator()
            func addNext() {
                guard canWrite, !Task.isCancelled, !hearing.isDiskSilent, let song = pending.next() else { return }
                group.addTask(priority: .utility) { (song.path, await ask(song, mark: ScanJournalReplay.readingMark, in: journal)) }
            }
            for _ in 0..<Self.readers { addNext() }
            for await (path, answer) in group {
                hearing.hear(answer, from: path)
                if canWrite, hearing.isFull { canWrite = keep(&hearing) }
                addNext()
            }
        }
        if canWrite { _ = keep(&hearing) }
        guard !open.isEmpty else { return 0 }
        MidgarLog.info(
            "Read the tags of \(hearing.heard) known songs for their year and genres: \(hearing.stating) state one, \(hearing.renamed) were filed by their names until now, \(open.count - hearing.heard) left for later",
            category: .content
        )
        return hearing.stating + hearing.renamed
    }

    /// The songs nobody has asked, and with them those whose file was replaced since it stopped the app.
    private func unaskedSongs() -> [UnaskedSong] {
        do {
            try ScanJournal.releaseReplacedFiles(under: root, in: records) { try database.forgetSongDetails(of: $0) }
            return try database.songsWithoutDetails()
        } catch {
            MidgarLog.error("The songs whose year and genres are not read could not be listed: \(error.localizedDescription)", category: .database)
            return []
        }
    }

    /// A file that is late on a disk that still hands it over is one nothing gets through, so it names nothing.
    private func ask(_ song: UnaskedSong, mark: Character, in journal: ScanJournal) async -> Answer {
        let file = root.appendingPathComponent(song.path, isDirectory: false)
        guard await Self.isHere(file) else { return .isNotHere }
        journal.note(mark, song.path)
        defer { journal.note(ScanJournalReplay.doneMark, song.path) }
        let answer = await Deadline.value(within: readLimit) { song.isFiledByName ? await names(file) : await states(file) }
        guard let answer else { return await handsOver(file) ? .states(SongDetails()) : .isLate }
        if let answer { return answer }
        return await Self.isHere(file) ? .states(SongDetails()) : .isNotHere
    }

    private func states(_ file: URL) async -> Answer? {
        await read(file).map(Answer.states)
    }

    private func names(_ file: URL) async -> Answer? {
        let refresh = await MetadataService.refresh(from: file)
        return refresh.tagged == nil ? nil : .names(refresh)
    }

    /// Whether the file is on this disk. One that iCloud Drive made room for is only named here, and reading it would download it.
    private static func isHere(_ file: URL) async -> Bool {
        await DiskWork.run {
            var facts = stat()
            guard stat(file.path, &facts) == 0, facts.st_mode & S_IFMT == S_IFREG else { return false }
            return facts.st_flags & UInt32(SF_DATALESS) == 0
        }
    }

    /// Whether the bytes in the middle of the file, where no tag was looked for, arrive from the disk itself.
    private static func diskHandsOver(_ file: URL) async -> Bool {
        let hasArrived = await Deadline.value(within: .seconds(5)) {
            await DiskWork.run {
                guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
                defer { try? handle.close() }
                _ = fcntl(handle.fileDescriptor, F_NOCACHE, 1)
                do {
                    try handle.seek(toOffset: handle.seekToEnd() / 2)
                    _ = try handle.read(upToCount: 64 * 1024)
                    return true
                } catch {
                    return false
                }
            }
        }
        return hasArrived ?? false
    }

    private func keep(_ hearing: inout Hearing) -> Bool {
        do {
            try database.keepSongDetails(hearing.songs)
            for (path, refresh) in hearing.refiled { try database.refreshMetadata(relativePath: path, with: refresh) }
            hearing.noteWritten()
            return true
        } catch {
            MidgarLog.error("The year and genres of songs could not be kept: \(error.localizedDescription)", category: .database)
            return false
        }
    }
}
