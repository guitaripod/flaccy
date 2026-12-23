import FlaccyCore
import FlaccyEngine
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import flaccy

/// Playlists other players exported: which files count as one, what becomes of them, and what Flaccy says afterwards. The
/// sentences are the ones Linux shows, checked in `linux/src/ui/playlist_import.rs`.
@MainActor
struct PlaylistImporterTests {

    private func withScratch(_ body: (_ folder: URL, _ database: DatabaseManager) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-playlists-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder, DatabaseManager(path: folder.appendingPathComponent("library.sqlite").path))
    }

    private func write(_ lines: [String], to url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(lines.joined(separator: "\r\n").utf8).write(to: url)
        return url
    }

    private let album = Album(
        title: "Night Ferry", artist: "Corvid & Crane", artwork: nil,
        tracks: ["Low Tide", "Harbor Lights"].enumerated().map { index, title in
            Track(
                fileURL: URL(fileURLWithPath: "/lib/\(title).flac"), title: title, artist: "Corvid & Crane", albumTitle: "Night Ferry",
                albumArtist: nil, trackNumber: index + 1, duration: 200, artwork: nil, dbID: Int64(index)
            )
        },
        year: nil, genre: nil
    )

    private func report(
        saved: [(String, Int)] = [], missing: [String] = [], unopened: [String] = [], unreadable: [String] = [],
        unsaved: [String] = []
    ) -> PlaylistImporter.Report {
        PlaylistImporter.Report(
            saved: saved.enumerated().map { PlaylistImport.Saved(id: Int64($0), name: $1.0, added: $1.1) },
            missing: missing, unopened: unopened, unreadable: unreadable, unsaved: unsaved
        )
    }

    @Test func theFilePickerOffersPlaylistsAndASplitSetsThemApartFromMusic() {
        #expect(Set(PlaylistImporter.contentTypes.map(\.identifier)) == ["public.m3u-playlist", "public.pls-playlist"])
        let urls = ["Road Trip.m3u8", "Low Tide.flac", "RAIN.M3U", "Night Ferry", "Sleep.pls"].map { URL(fileURLWithPath: "/Files/\($0)") }
        let split = PlaylistImporter.split(urls)
        #expect(split.playlists == [urls[0], urls[2], urls[4]])
        #expect(split.others == [urls[1], urls[3]])
    }

    @Test func aFileBecomesAPlaylistAndOneWithoutSongsIsNamed() async throws {
        try await withScratch { folder, database in
            let list = try write(
                ["#EXTM3U", "#EXTINF:180,Corvid & Crane - Slush", "D:\\Slush.mp3", "#EXTINF:200,Corvid & Crane - Low Tide", "D:\\Low Tide.mp3"],
                to: folder.appendingPathComponent("Road Trip.m3u8")
            )
            let page = try write(["<!DOCTYPE html>", "<title>Sign In</title>"], to: folder.appendingPathComponent("Rain.m3u"))
            let gone = folder.appendingPathComponent("Gone.pls")
            let files = await PlaylistImporter.read([list, page, gone])
            let report = await PlaylistImporter.save(files, from: [album], under: "/lib", in: database)
            #expect(report.saved.map(\.name) == ["Road Trip"] && report.saved.map(\.added) == [1])
            #expect(report.missing == ["Corvid & Crane - Slush"])
            #expect(report.unreadable == ["Rain.m3u"])
            #expect(report.unopened == ["Gone.pls"])
            #expect(report.unsaved.isEmpty)
            #expect(try database.fetchAllPlaylists().map(\.name) == ["Road Trip"])
        }
    }

    @Test func aFileLeavesTheInboxOnceAllItsSongsAreInAPlaylist() async throws {
        try await withScratch { _, database in
            let inbox = LibraryPaths.root.appendingPathComponent("Inbox", isDirectory: true)
            let whole = try write(["Low Tide.mp3", "Harbor Lights.mp3"], to: inbox.appendingPathComponent("Whole \(UUID().uuidString).m3u"))
            let part = try write(["Low Tide.mp3", "Slush.mp3"], to: inbox.appendingPathComponent("Part \(UUID().uuidString).m3u"))
            defer { try? FileManager.default.removeItem(at: part) }
            let report = await PlaylistImporter.save(await PlaylistImporter.read([whole, part]), from: [album], under: "/lib", in: database)
            #expect(report.saved.map(\.added) == [2, 1])
            #expect(!FileManager.default.fileExists(atPath: whole.path))
            #expect(FileManager.default.fileExists(atPath: part.path))
        }
    }

    @Test func onlyAWaitThatLastsLongerThanAMomentIsShown() async {
        var signs: [String] = []
        func imported(taking time: Duration, patience: Duration) async -> Int {
            await PlaylistImporter.showingWait(
                longerThan: patience, show: { signs.append("shown"); return 7 }, hide: { signs.append("hidden \($0)") }
            ) {
                try? await Task.sleep(for: time)
                return 3
            }
        }
        #expect(await imported(taking: .zero, patience: .seconds(60)) == 3)
        #expect(signs.isEmpty)
        #expect(await imported(taking: .milliseconds(400), patience: .milliseconds(20)) == 3)
        #expect(signs == ["shown", "hidden 7"])
    }

    @Test func anImportWithNothingLeftToDoIsSaidInPassing() {
        #expect(PlaylistImportCopy.toast(report(saved: [("Road Trip", 24)])) == .init(message: "Added 24 songs to Road Trip", kind: .added))
        #expect(PlaylistImportCopy.toast(report(saved: [("Road Trip", 0)])) == .init(message: "Already in \u{201C}Road Trip\u{201D}", kind: .nothingNew))
        #expect(PlaylistImportCopy.toast(report(saved: [("Road Trip", 3), ("Rain", 0)])) == .init(message: "Imported 2 playlists", kind: .added))
        #expect(PlaylistImportCopy.toast(report()) == nil)
        #expect(PlaylistImportCopy.notices(report(saved: [("Road Trip", 24)])).isEmpty)
        #expect(PlaylistImportCopy.toast(report(unsaved: ["Rain"]))?.message
            == "Couldn't create \u{201C}Rain\u{201D} \u{2014} the library database couldn't be written. Check free disk space and try again.")
    }

    @Test func missingSongsAreNamedInANoticeTheFirstFiveOfMany() {
        let advice = "Add the music to Flaccy, then import again to fill in the gaps."
        func notice(_ count: Int) -> PlaylistImportCopy.Notice? {
            PlaylistImportCopy.notices(report(saved: [("Road Trip", 3)], missing: (1...count).map { "Song \($0)" })).first
        }
        #expect(notice(1)?.title == "1 song isn\u{2019}t in your library")
        #expect(notice(1)?.message == "Song 1\n\n\(advice)")
        #expect(notice(6)?.message == "Song 1\nSong 2\nSong 3\nSong 4\nSong 5\nSong 6\n\n\(advice)")
        #expect(notice(9)?.title == "9 songs aren\u{2019}t in your library")
        #expect(notice(9)?.message == "Song 1\nSong 2\nSong 3\nSong 4\nSong 5\n\u{2026}and 4 more\n\n\(advice)")
        #expect(notice(9)?.songs.count == 9)
        #expect(PlaylistImportCopy.toast(report(saved: [("Road Trip", 3)], missing: ["Song 1"])) == nil)
    }

    @Test func aFileThatCouldNotBeReadIsExplainedBeforeTheSongsAnotherOneLacks() {
        let notices = PlaylistImportCopy.notices(
            report(missing: ["Slush"], unopened: ["Gone.pls"], unreadable: ["Rain.m3u", "Sleep.pls"])
        )
        #expect(notices.map(\.title) == [
            "Can\u{2019}t read \u{201C}Gone.pls\u{201D}", "Can\u{2019}t read \u{201C}Rain.m3u and Sleep.pls\u{201D}",
            "1 song isn\u{2019}t in your library",
        ])
        #expect(notices[0].message.hasPrefix("Check the connection") && notices[0].songs.isEmpty)
        #expect(notices[1].message.hasPrefix("Flaccy found no songs inside.") && notices[1].songs.isEmpty)
    }
}
