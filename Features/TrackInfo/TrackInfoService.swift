import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Get Info for the iPhone, iPad and Mac: reads the songs a sheet edits, saves what the person changed and puts it
/// in front of them everywhere at once (the library, the queue, Now Playing and the lock screen). The rules live in
/// `TrackInfoForm`; the storage and its guard against rescans in `DatabaseManager+TrackEdits`.
enum TrackInfoService {

    /// Posted after a save or a revert, with the stored paths of the songs whose details changed (`pathsKey`) and
    /// the addresses of every song the sheet edited (`urlsKey`, a `Set<URL>`), which an album's year or genre alone
    /// changes too.
    nonisolated static let didChange = Notification.Name("com.midgarcorp.flaccy.TrackInfoDidChange")
    nonisolated static let pathsKey = "paths"
    nonisolated static let urlsKey = "urls"

    /// The songs one sheet edits, read when it opens.
    struct Session {
        let tracks: [Track]
        let snapshots: [TrackInfoSnapshot]
        let album: Album?
        var form: TrackInfoForm

        /// The fields any of the songs has set by hand, which Revert would undo.
        var editedFields: TrackInfoField {
            snapshots.reduce(into: TrackInfoField()) { $0.formUnion($1.edited) }
        }

        var trackIDs: [Int64] { snapshots.map(\.trackID) }
    }

    enum Failure: LocalizedError {
        case notInLibrary

        var errorDescription: String? {
            String(localized: "These songs are no longer in your library")
        }
    }

    /// Reads `tracks` from the library for a sheet. `album` is the release whose year and genre the sheet shows;
    /// for one song it is the album the song is filed under.
    static func open(tracks: [Track], album: Album? = nil) async throws -> Session {
        let ids = tracks.compactMap(\.dbID)
        let snapshots = try await Task.detached { try DatabaseManager.shared.trackInfo(trackIDs: ids) }.value
        guard !snapshots.isEmpty else { throw Failure.notInLibrary }
        let release = album ?? tracks.first.flatMap(Self.album(containing:))
        let form = TrackInfoForm(songs: snapshots.map(\.values), year: release?.year, genre: release?.genre)
        return Session(tracks: tracks, snapshots: snapshots, album: release, form: form)
    }

    /// Saves what the sheet changed. Returns the songs as the library holds them now.
    @discardableResult
    static func save(_ session: Session) async throws -> [Track] {
        let form = session.form
        let ids = session.trackIDs
        let album = session.album
        let edit = form.edit
        let year = form.yearChange
        let genre = form.genreChange
        let result = try await Task.detached {
            let db = DatabaseManager.shared
            let saved = try db.editTrackInfo(trackIDs: ids, edit: edit)
            if year != nil || genre != nil {
                try db.setAlbumDetails(
                    trackIDs: ids,
                    displayTitle: album?.title ?? edit.values.albumTitle,
                    displayArtist: album?.artist ?? edit.values.artist,
                    year: year,
                    genre: genre
                )
            }
            return saved
        }.value
        MidgarLog.info(
            "Get Info saved \(edit.fields.rawValue) on \(result.paths.count) of \(ids.count) songs", category: .content
        )
        return await publish(paths: result.paths, albumChanged: year != nil || genre != nil, session: session)
    }

    /// Forgets every detail set by hand on the sheet's songs.
    @discardableResult
    static func revert(_ session: Session) async throws -> [Track] {
        let ids = session.trackIDs
        let result = try await Task.detached { try DatabaseManager.shared.revertTrackInfo(trackIDs: ids) }.value
        MidgarLog.info("Get Info reverted \(result.paths.count) songs", category: .content)
        return await publish(paths: result.paths, albumChanged: false, session: session)
    }

    /// The album a song is filed under in the library as it stands.
    static func album(containing track: Track) -> Album? {
        Library.shared.albums.first { album in album.tracks.contains { $0.fileURL == track.fileURL } }
    }

    /// The album that holds most of `tracks` after an edit, which is where a page showing them should go next.
    static func album(holdingMostOf tracks: [Track]) -> Album? {
        let urls = Set(tracks.map(\.fileURL))
        var best: (album: Album, count: Int)?
        for album in Library.shared.albums {
            let count = album.tracks.count { urls.contains($0.fileURL) }
            if count > 0, count > (best?.count ?? 0) { best = (album, count) }
        }
        return best?.album
    }

    private static func publish(paths: [String], albumChanged: Bool, session: Session) async -> [Track] {
        guard !paths.isEmpty || albumChanged else { return session.tracks }
        await Library.shared.reloadFromDatabase()
        SongVolumeStore.shared.reload()
        let urls = Set(session.tracks.map(\.fileURL))
        let fresh = Library.shared.allTracks.filter { urls.contains($0.fileURL) }
        AudioPlayer.shared.adoptEditedTracks(Dictionary(fresh.map { ($0.fileURL, $0) }, uniquingKeysWith: { first, _ in first }))
        NotificationCenter.default.post(name: didChange, object: nil, userInfo: [pathsKey: paths, urlsKey: urls])
        return fresh
    }
}
