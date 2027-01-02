import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Hide Song and the way back from it, for the iPhone, the iPad and the Mac. Hiding takes songs out of the library wherever it
/// is shown or played while their files stay where they are; the Hidden Songs list in Settings shows them again.
@MainActor
enum HiddenSongs {

    /// What a hide did: the words for the toast, and the keys its Undo shows again.
    struct Change {
        let message: String
        let keys: [String]
    }

    /// Hides `tracks`, which leave the queue and the library. Nil when there was nothing left to hide.
    static func hide(_ tracks: [Track]) async throws -> Change? {
        let keys = try DatabaseManager.shared.hideSongs(fileURLs: tracks.map { LibraryPaths.relativePath(of: $0.fileURL) })
        guard !keys.isEmpty else { return nil }
        MidgarLog.info("Hid \(keys.count) songs", category: .content)
        let files = try files(at: DatabaseManager.shared.hiddenTrackPaths()).union(tracks.map(\.fileURL))
        AudioPlayer.shared.handleDeletedTracks(files)
        await Library.shared.reloadFromDatabase()
        announce(files)
        return Change(message: HiddenSongsCopy.hid(tracks), keys: keys)
    }

    /// Shows hidden songs again, wherever they were. False when that could not be saved.
    @discardableResult
    static func show(keys: [String]) async -> Bool {
        let returned: Set<String>
        do {
            let hidden = try DatabaseManager.shared.hiddenTrackPaths()
            let shown = try DatabaseManager.shared.showHiddenSongs(keys: keys)
            returned = hidden.subtracting(try DatabaseManager.shared.hiddenTrackPaths())
            MidgarLog.info("Showing \(shown) hidden songs again", category: .content)
        } catch {
            noteFailure(error)
            return false
        }
        await Library.shared.reloadFromDatabase()
        let files = files(at: returned)
        let albums = Library.shared.albums.filter { $0.tracks.contains { files.contains($0.fileURL) } }
        announce(Set(albums.flatMap(\.tracks).map(\.fileURL)))
        return true
    }

    /// Every hidden song, by title; none when they cannot be read.
    static func all() -> [HiddenSong] {
        do {
            return try DatabaseManager.shared.hiddenSongs()
        } catch {
            noteFailure(error)
            return []
        }
    }

    static func noteFailure(_ error: any Error) {
        MidgarLog.error("Hidden songs failed: \(error.localizedDescription)", category: .database)
    }

    /// The files of the songs the library lists at the stored `paths`.
    private static func files(at paths: Set<String>) -> Set<URL> {
        Set(Library.shared.allTracks.map(\.fileURL).filter { paths.contains(LibraryPaths.relativePath(of: $0)) })
    }

    /// Has every open page that shows one of `files` read its songs again, as it does after Get Info changed them.
    private static func announce(_ files: Set<URL>) {
        NotificationCenter.default.post(
            name: TrackInfoService.didChange, object: nil,
            userInfo: [TrackInfoService.pathsKey: [String](), TrackInfoService.urlsKey: files]
        )
    }
}

/// The words of Hide Song, the same on the iPhone, the iPad and the Mac.
enum HiddenSongsCopy {

    static var hide: String { String(localized: "Hide Song") }
    static func hide(_ count: Int) -> String { count == 1 ? hide : String(localized: "Hide \(count) Songs") }
    static var title: String { String(localized: "Hidden Songs") }
    static var titleMenu: String { String(localized: "Hidden Songs…") }
    static var footer: String {
        String(localized: "Songs you hide leave your library, search, shuffle and stations. Their files stay where they are.")
    }
    static var none: String { String(localized: "No Hidden Songs") }
    static var showAgain: String { String(localized: "Show Again") }
    static var showAll: String { String(localized: "Show All") }
    static var undo: String { PlaylistCopy.undo }
    static var failed: String {
        String(localized: "Couldn't change the hidden songs — the library database couldn't be written. Check free disk space and try again.")
    }

    static func hid(_ tracks: [Track]) -> String {
        guard tracks.count == 1, let track = tracks.first else { return String(localized: "Hid \(tracks.count) songs") }
        return String(localized: "Hid \u{201C}\(track.title)\u{201D}")
    }

    static func detail(_ song: HiddenSongDocument) -> String {
        [song.artist, song.album].filter { !$0.isEmpty }.joinedByDots()
    }
}
