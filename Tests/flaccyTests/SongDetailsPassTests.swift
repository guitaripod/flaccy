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

        /// `filedByName` are songs whose files did not answer the scan that found them.
        init(songs: [String], filedByName: Set<String> = []) throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("flaccy-song-details-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            database = try DatabaseManager(path: root.appendingPathComponent("library.sqlite").path)
            try database.insertTracks(songs.map { path in
                TrackRecord(
                    fileURL: path, title: path, artist: "North Window", albumTitle: "Paper Boats", trackNumber: 1,
                    duration: filedByName.contains(path) ? 0 : 200, dateAdded: Date(), playCount: 0, aiAnalyzed: false, codec: "FLAC"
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

        var unasked: [String] {
            get throws { try database.songsWithoutDetails().map(\.path) }
        }

        var hasJournal: Bool {
            FileManager.default.fileExists(atPath: records.appendingPathComponent(ScanJournal.Pass.details.rawValue).path)
        }

        /// A pass that reads the files themselves.
        var honestPass: SongDetailsPass {
            SongDetailsPass(database: database, root: root, records: records)
        }

        /// A pass that hears `answer` from every file. It is given the file's name.
        func pass(
            limit: Duration = .seconds(20), answer: @escaping @Sendable (String) async -> SongDetails?
        ) -> SongDetailsPass {
            var pass = honestPass
            pass.readLimit = limit
            pass.read = { [state] file in
                state.withLock {
                    $0.paths.append(file.lastPathComponent)
                    $0.open += 1
                    $0.mostAtOnce = max($0.mostAtOnce, $0.open)
                }
                defer { state.withLock { $0.open -= 1 } }
                return await answer(file.lastPathComponent)
            }
            return pass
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
        #expect(await shelf.honestPass.run() == 1)
        #expect(try shelf.album.year == "1998")
        #expect(try shelf.album.genre == "Jazz")
    }

    @Test func aSongThatWasFiledByItsNameIsFiledByItsTags() async throws {
        let shelf = try Shelf(songs: ["one.mp3", "two.mp3", "three.mp3"], filedByName: ["one.mp3", "two.mp3"])
        for name in ["one.mp3", "three.mp3"] {
            try shelf.put(
                TaggedSong.mp3([("TIT2", "Harbour"), ("TPE1", "Lantern Row"), ("TALB", "Low Tide"), ("TYER", "1998")], in: .isoLatin1), at: name
            )
        }
        #expect(await shelf.honestPass.run() == 2)
        let songs = try shelf.database.fetchAllTracks().sorted { $0.fileURL < $1.fileURL }
        #expect(songs.map(\.fileURL) == ["one.mp3", "three.mp3", "two.mp3"])
        #expect(songs.map(\.title) == ["Harbour", "three.mp3", "two.mp3"])
        #expect(songs.map(\.albumTitle) == ["Low Tide", "Paper Boats", "Paper Boats"])
        #expect(songs[0].duration > 0)
        #expect(songs.map(\.taggedYear) == ["1998", "1998", ""])
        #expect(try shelf.unasked.isEmpty)
    }

    @Test func aFileThatIsNoSongIsNotAskedAgain() async throws {
        let shelf = try Shelf(songs: Self.songs(3))
        #expect(await shelf.pass { _ in nil }.run() == 0)
        #expect(try shelf.unasked.isEmpty)
        #expect(try !shelf.album.isYearKnown)
    }

    @Test func aSongWhoseFileIsAwayIsAskedWhenItIsBack() async throws {
        let shelf = try Shelf(songs: Self.songs(3))
        try shelf.remove("002.flac")
        #expect(await shelf.pass { _ in Self.jazz }.run() == 2)
        #expect(shelf.asked.sorted() == ["001.flac", "003.flac"])
        #expect(try shelf.unasked == ["002.flac"])
        try shelf.put(Data(), at: "002.flac")
        #expect(await shelf.pass { _ in Self.jazz }.run() == 1)
        #expect(try shelf.unasked.isEmpty)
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
        #expect(try shelf.unasked == ["002.flac"])
    }

    @Test func aFileThatNeverAnswersIsTakenForOneThatNamesNothingWhenItsDiskDoes() async throws {
        let shelf = try Shelf(songs: Self.songs(20))
        try shelf.put(Data(repeating: 7, count: 100_000), at: "004.flac")
        let gate = Gate()
        var pass = shelf.pass(limit: .milliseconds(300)) { name in
            if ["004.flac", "005.flac"].contains(name) { await gate.pass() }
            return Self.jazz
        }
        let handsOver = pass.handsOver
        pass.handsOver = { file in file.lastPathComponent == "004.flac" ? await handsOver(file) : false }
        #expect(await pass.run() == 18)
        #expect(try shelf.unasked == ["005.flac"])
        await gate.open()
    }

    @Test func aDiskThatStopsAnsweringIsAskedLater() async throws {
        let shelf = try Shelf(songs: Self.songs(40))
        let gate = Gate()
        var pass = shelf.pass(limit: .milliseconds(300)) { name in
            if name > "010.flac" { await gate.pass() }
            return Self.jazz
        }
        pass.handsOver = { _ in false }
        #expect(await pass.run() == 10)
        #expect(try shelf.unasked == Array(Self.songs(40).dropFirst(10)))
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
        #expect(try shelf.unasked.count == 2)
        #expect(!shelf.hasJournal)
        #expect(await shelf.pass { _ in Self.jazz }.run() == 2)
    }

    @Test func theSongsBeingReadWhenTheAppStoppedAreReadOneAtATime() async throws {
        let shelf = try Shelf(songs: Self.songs(3))
        try ScanJournal.leave(Self.songs(3).map { (ScanJournalReplay.readingMark, $0) }, by: .details, in: shelf.records)
        let pass = shelf.pass { _ in
            try? await Task.sleep(for: .milliseconds(20))
            return Self.jazz
        }
        #expect(await pass.run() == 3)
        #expect(shelf.mostAtOnce == 1)
        #expect(ScanJournal.quarantinedPaths(in: shelf.records).isEmpty)
    }

    @Test func theSongThatStoppedTheAppOnItsOwnIsNotReadUntilItsFileIsReplaced() async throws {
        let shelf = try Shelf(songs: Self.songs(3))
        try ScanJournal.leave([(ScanJournalReplay.aloneMark, "002.flac")], by: .details, in: shelf.records)
        #expect(await shelf.pass { _ in Self.jazz }.run() == 2)
        #expect(shelf.asked.sorted() == ["001.flac", "003.flac"])
        #expect(try shelf.unasked.isEmpty)

        try shelf.database.forgetSongDetails(of: Self.songs(3))
        #expect(await shelf.pass { _ in Self.jazz }.run() == 2)
        #expect(!shelf.asked.contains("002.flac"))
        #expect(ScanJournal.quarantinedPaths(in: shelf.records) == ["002.flac"])

        try shelf.put(Data([1]), at: "002.flac")
        #expect(await shelf.pass { _ in Self.jazz }.run() == 1)
        #expect(shelf.asked.last == "002.flac")
        #expect(ScanJournal.quarantinedPaths(in: shelf.records).isEmpty)
    }

    /// Versions before 2.4.1 kept only the paths, so a file one of them put away is known by what it is now.
    @Test func aFilePutAwayByAnEarlierVersionIsNotReadUntilItIsReplaced() async throws {
        let shelf = try Shelf(songs: Self.songs(2))
        try FileManager.default.createDirectory(at: shelf.records, withIntermediateDirectories: true)
        try Data(#"["002.flac","gone.flac"]"#.utf8).write(to: shelf.records.appendingPathComponent("scan-quarantine.json"))
        #expect(ScanJournal.quarantinedPaths(in: shelf.records) == ["002.flac", "gone.flac"])
        #expect(await shelf.pass { _ in Self.jazz }.run() == 1)
        #expect(shelf.asked == ["001.flac"])

        try shelf.put(Data([1]), at: "002.flac")
        #expect(await shelf.pass { _ in Self.jazz }.run() == 1)
        #expect(shelf.asked == Self.songs(2))
        #expect(ScanJournal.quarantinedPaths(in: shelf.records) == ["gone.flac"])
    }

    @Test func aReplacedFileStaysAwayWhileTheLibraryCannotForgetTheOldOne() throws {
        let shelf = try Shelf(songs: ["1.flac"])
        try ScanJournal.leave([(ScanJournalReplay.aloneMark, "1.flac")], by: .scan, in: shelf.records)
        ScanJournal(.scan, paths: ["1.flac"], under: shelf.root, in: shelf.records).close()
        try shelf.put(Data([1]), at: "1.flac")
        #expect(throws: CocoaError.self) {
            try ScanJournal.releaseReplacedFiles(under: shelf.root, in: shelf.records) { _ in throw CocoaError(.fileWriteOutOfSpace) }
        }
        #expect(ScanJournal.quarantinedPaths(in: shelf.records) == ["1.flac"])
        var forgotten: Set<String> = []
        ScanJournal.releaseReplacedFiles(under: shelf.root, in: shelf.records) { forgotten = $0 }
        #expect(forgotten == ["1.flac"])
        #expect(ScanJournal.quarantinedPaths(in: shelf.records).isEmpty)
    }

    /// A pass over some songs says nothing about the others, while a scan has seen every file there is.
    @Test func onlyAScanForgetsAFileThatIsGone() throws {
        let shelf = try Shelf(songs: [])
        try ScanJournal.leave([(ScanJournalReplay.aloneMark, "a.flac")], by: .details, in: shelf.records)
        ScanJournal(.details, paths: ["a.flac"], in: shelf.records).close()
        #expect(ScanJournal(.revisions, paths: ["b.flac"], in: shelf.records).quarantined == ["a.flac"])
        #expect(ScanJournal(.scan, paths: ["a.flac", "b.flac"], in: shelf.records).quarantined == ["a.flac"])
        #expect(ScanJournal(.scan, paths: ["b.flac"], in: shelf.records).quarantined.isEmpty)
        #expect(ScanJournal.quarantinedPaths(in: shelf.records).isEmpty)
    }
}
