import Foundation
import Testing
@testable import flaccy

struct OpenedMusicTests {

    /// Runs `body` with an empty library folder and a folder outside it, and removes both afterwards.
    private func withScratch(_ body: (_ library: URL, _ outside: URL) async throws -> Void) async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-opened-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let library = base.appendingPathComponent("Library", isDirectory: true)
        let outside = base.appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try await body(library, outside)
    }

    @discardableResult
    private func write(_ name: String, in folder: URL, bytes: Int = 5) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    private func imported(_ urls: [URL], into library: URL) async -> LibraryImportOutcome {
        await LibraryImporter.run(urls, into: library, progress: { _ in }, decideReplacements: { _ in .keepBoth })
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    @Test func aHandedOverFileLandsAtTheTopOfTheLibraryUnderItsOwnName() async throws {
        try await withScratch { library, outside in
            let song = try write("07 Night Ferry.flac", in: outside)
            let outcome = await imported([song], into: library)
            #expect(outcome.landed == [LandedSong(source: song, path: "07 Night Ferry.flac")])
            #expect(outcome.imported == 1)
        }
    }

    @Test func aSongWhoseNameIsTakenByAnotherSongLandsBesideItAndThatIsWhatIsReported() async throws {
        try await withScratch { library, outside in
            try write("Track 01.flac", in: library, bytes: 5)
            let song = try write("Track 01.flac", in: outside, bytes: 9)
            let outcome = await imported([song], into: library)
            #expect(outcome.landed.map(\.path) == ["Track 01_1.flac"])
            #expect(exists(library.appendingPathComponent("Track 01_1.flac")))
        }
    }

    @Test func aSongTheLibraryAlreadyHoldsIsReportedWhereItLies() async throws {
        try await withScratch { library, outside in
            try write("Track 01.flac", in: library, bytes: 5)
            let song = try write("Track 01.flac", in: outside, bytes: 5)
            let outcome = await imported([song], into: library)
            #expect(outcome.landed == [LandedSong(source: song, path: "Track 01.flac")])
            #expect(outcome.imported == 0)
            #expect(outcome.skipped == 1)
        }
    }

    @Test func aFileAlreadyInsideTheLibraryIsFoundWhereItLies() async throws {
        try await withScratch { library, _ in
            let song = try write("Aurelia Vance/Night Ferry/01 Harbor.flac", in: library)
            let outcome = await imported([song], into: library)
            #expect(outcome.landed.map(\.path) == ["Aurelia Vance/Night Ferry/01 Harbor.flac"])
        }
    }

    @Test func aFolderKeepsItsTreeAndOnlyItsMusicLands() async throws {
        try await withScratch { library, outside in
            let album = outside.appendingPathComponent("Night Ferry", isDirectory: true)
            try write("02 Tide.flac", in: album)
            try write("01 Harbor.flac", in: album)
            try write("01 Harbor.lrc", in: album)
            try write("cover.jpg", in: album)
            try write("03 Lantern.ape", in: album)
            let outcome = await imported([album], into: library)
            #expect(outcome.landed.map(\.path) == ["Night Ferry/01 Harbor.flac", "Night Ferry/02 Tide.flac"])
        }
    }

    @Test func aFormatFlaccyDoesNotPlayLandsNowhere() async throws {
        try await withScratch { library, outside in
            let song = try write("Lantern.ape", in: outside)
            #expect(await imported([song], into: library).landed.isEmpty)
        }
    }

    @Test func oggAndOpusLandWhereTheSystemPlaysThem() async throws {
        try await withScratch { library, outside in
            let songs = try ["Lantern.ogg", "Harbor.opus"].map { try write($0, in: outside) }
            let landed = await imported(songs, into: library).landed.map(\.path).sorted()
            #expect(landed == (SongAsset.playsOgg ? ["Harbor.opus", "Lantern.ogg"] : []))
        }
    }

    @Test func handedOverFilesPlayInNameOrderWithNumbersReadAsNumbers() {
        let names = ["10 Ten.flac", "2 Two.flac", "1 One.flac"]
        let ordered = OpenedMusic.ordered(names.map { URL(fileURLWithPath: "/tmp/" + $0) })
        #expect(ordered.map(\.lastPathComponent) == ["1 One.flac", "2 Two.flac", "10 Ten.flac"])
    }

    @Test func aDeliveryTheImportTookIsClearedAndOneItDidNotTakeGoesBackToTheInbox() async throws {
        try await withScratch { library, waiting in
            let inbox = library.appendingPathComponent("Inbox", isDirectory: true)
            let taken = try write("0/01 Harbor.flac", in: waiting)
            let unplayable = try write("1/03 Lantern.ape", in: waiting)
            let outcome = await imported([taken, unplayable], into: library)
            let returned = OpenedMusic.settle(waiting, after: outcome, handingBackTo: inbox)
            #expect(returned.map(\.lastPathComponent) == ["03 Lantern.ape"])
            #expect(exists(inbox.appendingPathComponent("03 Lantern.ape")))
            #expect(exists(library.appendingPathComponent("01 Harbor.flac")))
            #expect(!exists(waiting))
        }
    }

    @Test func aDeliveryAnImportNeverReachedGoesBackWholeUnderAFreeName() async throws {
        try await withScratch { library, waiting in
            let inbox = library.appendingPathComponent("Inbox", isDirectory: true)
            try write("01 Harbor.flac", in: inbox, bytes: 3)
            try write("0/01 Harbor.flac", in: waiting, bytes: 9)
            try write("1/Night Ferry/02 Tide.flac", in: waiting)
            try write("1/Night Ferry/cover.jpg", in: waiting)
            try write("2/notes.txt", in: waiting)
            let returned = OpenedMusic.handBack(from: waiting, to: inbox)
            #expect(Set(returned.map(\.lastPathComponent)) == ["01 Harbor_1.flac", "Night Ferry"])
            #expect(exists(inbox.appendingPathComponent("Night Ferry/02 Tide.flac")))
            #expect(exists(inbox.appendingPathComponent("Night Ferry/cover.jpg")))
            #expect(!exists(inbox.appendingPathComponent("notes.txt")))
            #expect(!exists(waiting))
        }
    }

    @Test func aStoppedImportLeavesItsUncopiedSongsToBeHandedBack() async throws {
        try await withScratch { library, waiting in
            let inbox = library.appendingPathComponent("Inbox", isDirectory: true)
            let first = try write("0/01 Harbor.flac", in: waiting)
            let second = try write("1/02 Tide.flac", in: waiting)
            let stop = ImportStop()
            stop.request()
            let outcome = await LibraryImporter.run(
                [first, second], into: library, progress: { _ in }, decideReplacements: { _ in .keepBoth }, stop: stop)
            #expect(outcome.stopped == 2)
            #expect(outcome.landed.isEmpty)
            let returned = OpenedMusic.settle(waiting, after: outcome, handingBackTo: inbox)
            #expect(Set(returned.map(\.lastPathComponent)) == ["01 Harbor.flac", "02 Tide.flac"])
        }
    }
}
