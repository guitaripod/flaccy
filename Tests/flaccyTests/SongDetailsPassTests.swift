import FlaccyCore
import FlaccyEngine
import Foundation
import os
import Testing
@testable import flaccy

/// Songs a real database has held since before the year and the genres in their tags were kept, asked for them over a real folder.
/// The files hold nothing and a stand-in answers for them, except where a file's own tag is what is asked.
struct SongDetailsPassTests {

    /// A library folder with its database and the records of what is being read, and the files that were asked, in order.
    private final class Shelf: Sendable {

        private struct Asked {
            var paths: [String] = []
            var open = 0
            var mostAtOnce = 0
        }

        let root: URL
        let database: DatabaseManager
        private let state = OSAllocatedUnfairLock(initialState: Asked())

        init(songs: [String]) throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("flaccy-song-details-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            database = try DatabaseManager(path: root.appendingPathComponent("library.sqlite").path)
            try database.insertTracks(songs.map { path in
                TrackRecord(
                    fileURL: path, title: path, artist: "North Window", albumTitle: "Paper Boats", trackNumber: 1,
                    duration: 200, dateAdded: Date(), playCount: 0, aiAnalyzed: false, codec: "FLAC"
                )
            })
            for path in songs { try put(Data(), at: path) }
        }

        deinit {
            try? FileManager.default.removeItem(at: root)
        }

        var records: URL { root.appendingPathComponent("records", isDirectory: true) }
        var asked: [String] { state.withLock { $0.paths } }
        var mostAtOnce: Int { state.withLock { $0.mostAtOnce } }
        var album: AlbumInfoStatus {
            get throws { try database.fetchAlbumInfoStatus(title: "Paper Boats", artist: "North Window") }
        }

        func put(_ bytes: Data, at path: String) throws {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: file)
        }

        func remove(_ path: String) throws {
            try FileManager.default.removeItem(at: root.appendingPathComponent(path))
        }

        func leaveJournal(_ lines: [(Character, String)]) throws {
            let journal = records.appendingPathComponent(ScanJournal.Pass.details.rawValue)
            try FileManager.default.createDirectory(at: records, withIntermediateDirectories: true)
            try Data(lines.map { ScanJournalReplay.line($0.0, path: $0.1) }.joined().utf8).write(to: journal)
        }

        var hasJournal: Bool {
            FileManager.default.fileExists(atPath: records.appendingPathComponent(ScanJournal.Pass.details.rawValue).path)
        }

        /// A pass that hears `answer` from every file. It is given the file's name.
        func pass(
            limit: Duration = .seconds(20), answer: @escaping @Sendable (String) async -> SongDetails?
        ) -> SongDetailsPass {
            SongDetailsPass(database: database, root: root, records: records, readLimit: limit) { [state] file in
                state.withLock {
                    $0.paths.append(file.lastPathComponent)
                    $0.open += 1
                    $0.mostAtOnce = max($0.mostAtOnce, $0.open)
                }
                defer { state.withLock { $0.open -= 1 } }
                return await answer(file.lastPathComponent)
            }
        }
    }

    /// Lets everyone through once it is opened.
    private actor Gate {
        private var isOpen = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func pass() async {
            guard !isOpen else { return }
            await withCheckedContinuation { waiting.append($0) }
        }

        func open() {
            isOpen = true
            waiting.forEach { $0.resume() }
            waiting.removeAll()
        }
    }

    private nonisolated static let jazz = SongDetails(year: "1998", genre: "Jazz")

    private static func songs(_ count: Int) -> [String] {
        (1...count).map { String(format: "%03d.flac", $0) }
    }

    @Test func everySongIsAskedOnceAndItsAlbumShowsWhatItStates() async throws {
        let shelf = try Shelf(songs: Self.songs(450))
        #expect(await shelf.pass { _ in Self.jazz }.run() == 450)
        #expect(shelf.asked.sorted() == Self.songs(450))
        #expect(shelf.mostAtOnce <= 8)
        #expect(try shelf.album.year == "1998")
        #expect(try shelf.album.genre == "Jazz")
        #expect(await shelf.pass { _ in Self.jazz }.run() == 0)
        #expect(shelf.asked.count == 450)
        #expect(!shelf.hasJournal)
    }

    @Test func theYearAndGenreComeFromTheFilesOwnTag() async throws {
        let shelf = try Shelf(songs: ["one.mp3"])
        try shelf.put(TaggedSong.mp3([("TIT2", "One"), ("TYER", "1998"), ("TCON", "Jazz")], in: .isoLatin1), at: "one.mp3")
        #expect(await SongDetailsPass(database: shelf.database, root: shelf.root, records: shelf.records).run() == 1)
        #expect(try shelf.album.year == "1998")
        #expect(try shelf.album.genre == "Jazz")
    }

    @Test func aFileThatIsNoSongIsNotAskedAgain() async throws {
        let shelf = try Shelf(songs: Self.songs(3))
        #expect(await shelf.pass { _ in nil }.run() == 0)
        #expect(try shelf.database.pathsWithoutDetails().isEmpty)
        #expect(try !shelf.album.isYearKnown)
    }

    @Test func aSongWhoseFileIsAwayIsAskedWhenItIsBack() async throws {
        let shelf = try Shelf(songs: Self.songs(3))
        try shelf.remove("002.flac")
        #expect(await shelf.pass { _ in Self.jazz }.run() == 2)
        #expect(shelf.asked.sorted() == ["001.flac", "003.flac"])
        #expect(try shelf.database.pathsWithoutDetails() == ["002.flac"])
        try shelf.put(Data(), at: "002.flac")
        #expect(await shelf.pass { _ in Self.jazz }.run() == 1)
        #expect(try shelf.database.pathsWithoutDetails().isEmpty)
    }

    /// A file taken away between the look for it and the read of it is away, not a song that names nothing.
    @Test func aFileThatLeavesWhileItIsReadIsAskedLater() async throws {
        let shelf = try Shelf(songs: Self.songs(2))
        let gone = shelf.root.appendingPathComponent("002.flac")
        let pass = shelf.pass { name in
            guard name == "002.flac" else { return Self.jazz }
            try? FileManager.default.removeItem(at: gone)
            return nil
        }
        #expect(await pass.run() == 1)
        #expect(try shelf.database.pathsWithoutDetails() == ["002.flac"])
    }

    @Test func oneFileThatNeverAnswersIsTakenForOneThatNamesNothing() async throws {
        let shelf = try Shelf(songs: Self.songs(20))
        let gate = Gate()
        let pass = shelf.pass(limit: .milliseconds(300)) { name in
            if name == "004.flac" { await gate.pass() }
            return Self.jazz
        }
        #expect(await pass.run() == 19)
        #expect(try shelf.database.pathsWithoutDetails().isEmpty)
        await gate.open()
    }

    @Test func aDiskThatStopsAnsweringIsAskedLater() async throws {
        let shelf = try Shelf(songs: Self.songs(40))
        let gate = Gate()
        let pass = shelf.pass(limit: .milliseconds(300)) { name in
            if name > "010.flac" { await gate.pass() }
            return Self.jazz
        }
        #expect(await pass.run() == 10)
        #expect(try shelf.database.pathsWithoutDetails() == Array(Self.songs(40).dropFirst(10)))
        #expect(shelf.asked.count < 40)
        await gate.open()
    }

    @Test func aPassThatIsStoppedKeepsWhatItHeard() async throws {
        let shelf = try Shelf(songs: Self.songs(20))
        let gate = Gate()
        let pass = shelf.pass { name in
            if name > "010.flac" { await gate.pass() }
            return Self.jazz
        }
        let run = Task { await pass.run() }
        while shelf.asked.count < 18 { try await Task.sleep(for: .milliseconds(5)) }
        run.cancel()
        await gate.open()
        #expect(await run.value == 18)
        #expect(try shelf.database.pathsWithoutDetails().count == 2)
        #expect(!shelf.hasJournal)
        #expect(await shelf.pass { _ in Self.jazz }.run() == 2)
    }

    @Test func theSongsBeingReadWhenTheAppStoppedAreReadOneAtATime() async throws {
        let shelf = try Shelf(songs: Self.songs(3))
        try shelf.leaveJournal(Self.songs(3).map { (ScanJournalReplay.readingMark, $0) })
        let pass = shelf.pass { _ in
            try? await Task.sleep(for: .milliseconds(20))
            return Self.jazz
        }
        #expect(await pass.run() == 3)
        #expect(shelf.mostAtOnce == 1)
        #expect(ScanJournal.quarantinedPaths(in: shelf.records).isEmpty)
    }

    @Test func theSongThatStoppedTheAppOnItsOwnIsNeverReadAgain() async throws {
        let shelf = try Shelf(songs: Self.songs(3))
        try shelf.leaveJournal([(ScanJournalReplay.aloneMark, "002.flac")])
        #expect(await shelf.pass { _ in Self.jazz }.run() == 2)
        #expect(shelf.asked.sorted() == ["001.flac", "003.flac"])
        #expect(try shelf.database.pathsWithoutDetails().isEmpty)
        #expect(ScanJournal.quarantinedPaths(in: shelf.records) == ["002.flac"])
    }

    /// A pass over some songs says nothing about the others, while a scan has seen every file there is.
    @Test func onlyAScanForgetsAFileThatIsGone() throws {
        let shelf = try Shelf(songs: [])
        try shelf.leaveJournal([(ScanJournalReplay.aloneMark, "a.flac")])
        ScanJournal(.details, paths: ["a.flac"], in: shelf.records).close()
        #expect(ScanJournal(.details, paths: ["b.flac"], in: shelf.records).quarantined == ["a.flac"])
        #expect(ScanJournal(.scan, paths: ["a.flac", "b.flac"], in: shelf.records).quarantined == ["a.flac"])
        #expect(ScanJournal(.scan, paths: ["b.flac"], in: shelf.records).quarantined.isEmpty)
        #expect(ScanJournal.quarantinedPaths(in: shelf.records).isEmpty)
    }
}
