import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore
import UniformTypeIdentifiers

/// Makes playlists from the files other players export. A file names its songs and brings none along, so they are looked
/// up in the library, and music that was handed over together with a playlist has to be in it first.
enum PlaylistImporter {

    /// A playlist file as it was handed over. Its contents are read before anything else happens, because the folder it
    /// waits in may go away with the music that came beside it.
    nonisolated struct File: Sendable {
        let url: URL
        let data: Data?
    }

    /// What came of a number of files.
    nonisolated struct Report: Equatable, Sendable {
        /// The playlists their songs went into.
        var saved: [PlaylistImport.Saved] = []
        /// What they call the songs the library does not have.
        var missing: [String] = []
        /// The files that could not be opened.
        var unopened: [String] = []
        /// The files that name no songs.
        var unreadable: [String] = []
        /// The playlists the database could not take.
        var unsaved: [String] = []
    }

    /// The types a file picker offers and a drop is asked for.
    static let contentTypes = Array(Set(PlaylistFile.extensions.compactMap { UTType(filenameExtension: $0) }))

    /// The playlists among `urls`, and everything else.
    nonisolated static func split(_ urls: [URL]) -> (playlists: [URL], others: [URL]) {
        (urls.filter(isPlaylist), urls.filter { !isPlaylist($0) })
    }

    nonisolated static func isPlaylist(_ url: URL) -> Bool {
        PlaylistFile.extensions.contains(url.pathExtension.lowercased())
    }

    /// Reads the files, each fetched first by whoever provides it (iCloud Drive, a network share).
    @concurrent
    nonisolated static func read(_ urls: [URL]) async -> [File] {
        urls.map { url in
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            var data: Data?
            NSFileCoordinator().coordinate(readingItemAt: url, error: nil) { data = try? Data(contentsOf: $0, options: .mappedIfSafe) }
            return File(url: url, data: data)
        }
    }

    /// Puts the songs the files name into playlists. Right after a launch, and while a new music folder is read, it waits
    /// until the library shows all of its songs.
    static func save(_ files: [File]) async -> Report {
        guard !files.isEmpty else { return Report() }
        let deadline = ContinuousClock.now + .seconds(600)
        while !Library.shared.hasSettledFirstLoad || Library.shared.isListingPartial, .now < deadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
        let report = await save(files, from: Library.shared.albums, under: LibraryPaths.rootPath, in: .shared)
        report.saved.forEach { PlaylistRecents.noteUsed($0.id) }
        MidgarLog.info(
            "Playlist files: \(files.count) handed over, \(report.saved.count) playlists, \(report.saved.reduce(0) { $0 + $1.added }) songs added, \(report.missing.count) not in the library",
            category: .content
        )
        return report
    }

    /// Reads and saves playlists that came without music. A file may have to come from iCloud first, so a wait that lasts
    /// longer than a moment is shown.
    static func save<Sign: Sendable>(alone urls: [URL], show: @escaping @MainActor () -> Sign, hide: (Sign) -> Void) async -> Report {
        await showingWait(show: show, hide: hide) { await save(await read(urls)) }
    }

    /// Answers what `work` does. Once that takes longer than `patience`, `show` puts a sign of it on screen, and `hide`
    /// takes it away at the end.
    static func showingWait<Sign: Sendable, Result>(
        longerThan patience: Duration = .milliseconds(600), show: @escaping @MainActor () -> Sign, hide: (Sign) -> Void,
        during work: () async -> Result
    ) async -> Result {
        let sign = Task {
            try await Task.sleep(for: patience)
            return show()
        }
        let result = await work()
        sign.cancel()
        if let shown = try? await sign.value { hide(shown) }
        return result
    }

    @concurrent
    nonisolated static func save(_ files: [File], from albums: [Album], under root: String, in database: DatabaseManager) async -> Report {
        var reader = PlaylistImport(songs(on: albums), root: root)
        var report = Report()
        for file in files {
            let folder = file.url.deletingLastPathComponent().standardizedFileURL.path
            guard let data = file.data else {
                report.unopened.append(file.url.lastPathComponent)
                continue
            }
            guard let list = reader.list(in: data, named: file.url.lastPathComponent, from: folder) else {
                report.unreadable.append(file.url.lastPathComponent)
                continue
            }
            report.missing += PlaylistEditing.addition(existing: report.missing, adding: list.missing).added
            do {
                guard let saved = try PlaylistImport.save(list, in: database) else { continue }
                report.saved.append(saved)
                if list.missing.isEmpty { clearFromInbox(file.url) }
            } catch {
                MidgarLog.error("An imported playlist was not saved: \(error.localizedDescription)", category: .database)
                report.unsaved.append(list.name)
            }
        }
        return report
    }

    /// The songs a file may name: the ones the albums show, so a list from the days of MP3 finds the better copies that
    /// Clean Library shows in their place.
    nonisolated static func songs(on albums: [Album]) -> [PlaylistImport.Song] {
        albums.flatMap { CleanLibrarySetting.eachSongOnce(in: $0).tracks }.map { track in
            PlaylistImport.Song(
                path: LibraryPaths.relativePath(of: track.fileURL), title: track.title, artist: track.artist,
                album: track.albumTitle, seconds: track.duration
            )
        }
    }

    /// Deletes a file that has done its work from the Inbox, where the system leaves the copies other apps send, and the
    /// Inbox once it is empty. A file with songs missing stays there, to be picked again once they are in.
    nonisolated private static func clearFromInbox(_ url: URL) {
        #if os(iOS)
        let inbox = LibraryPaths.root.appendingPathComponent("Inbox", isDirectory: true).resolvingSymlinksInPath().path
        guard url.deletingLastPathComponent().resolvingSymlinksInPath().path == inbox else { return }
        try? FileManager.default.removeItem(at: url)
        guard let left = try? FileManager.default.contentsOfDirectory(atPath: inbox), left.isEmpty else { return }
        try? FileManager.default.removeItem(atPath: inbox)
        #endif
    }
}
