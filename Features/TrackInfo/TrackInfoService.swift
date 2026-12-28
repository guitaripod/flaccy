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

    /// One file whose FLAC tags could not be updated; the details are saved in the library, and the file keeps its old
    /// tags.
    nonisolated struct TagWriteFailure: Sendable, Equatable {
        let name: String
        let reason: String
    }

    /// What a save or revert changed: the songs as the library holds them now, and any files whose tags could not
    /// follow the change.
    nonisolated struct Outcome: Sendable {
        let tracks: [Track]
        let tagFailures: [TagWriteFailure]
    }

    /// Reads `tracks` from the library for a sheet. `album` is the release whose year and genre the sheet shows;
    /// for one song it is the album the song is filed under.
    static func open(tracks: [Track], album: Album? = nil) async throws -> Session {
        let ids = tracks.compactMap(\.dbID)
        let snapshots = try await Task.detached { try DatabaseManager.shared.trackInfo(trackIDs: ids) }.value
        guard !snapshots.isEmpty else { throw Failure.notInLibrary }
        let release = album ?? tracks.first.flatMap { Library.shared.album(holding: $0) }
        let single = tracks.count == 1 ? tracks.first : nil
        let form = TrackInfoForm(
            songs: snapshots.map(\.values), year: release?.year, genre: release?.genre,
            times: single.map(SongTimesStore.shared.times(for:)) ?? SongTimes(),
            durationMs: single.map { Int(($0.duration * 1000).rounded()) } ?? 0
        )
        return Session(tracks: tracks, snapshots: snapshots, album: release, form: form)
    }

    /// Saves what the sheet changed and writes the changed details into each local FLAC file. Returns the songs as
    /// the library holds them now, with any files whose tags could not be updated.
    @discardableResult
    static func save(_ session: Session) async throws -> Outcome {
        let form = session.form
        let ids = session.trackIDs
        let album = session.album
        let edit = form.edit
        let year = form.yearChange
        let genre = form.genreChange
        let times = form.timesChange
        let snapshots = session.snapshots
        let libraryRoot = LibraryPaths.root
        let song = snapshots.first.map { snapshot in
            (title: edit.fields.contains(.title) ? edit.values.title : snapshot.values.title,
             artist: edit.fields.contains(.artist) ? edit.values.artist : snapshot.values.artist)
        }
        let result = try await Writer.shared.run { () -> (paths: [String], tagFailures: [TrackTagWriteFailure]) in
            let db = DatabaseManager.shared
            let saved = edit.isEmpty ? [] : try db.editTrackInfo(trackIDs: ids, edit: edit).paths
            if let times, let song {
                try db.setSongTimes(title: song.title, artist: song.artist, times: times)
            }
            if year != nil || genre != nil {
                try db.setAlbumDetails(
                    trackIDs: ids,
                    displayTitle: album?.title ?? edit.values.albumTitle,
                    displayArtist: album?.artist ?? edit.values.artist,
                    year: year,
                    genre: genre
                )
            }
            let failures = TrackTagWriter.applySave(
                snapshots: snapshots, edit: edit, year: year, genre: genre, libraryRoot: libraryRoot
            )
            return (paths: saved, tagFailures: failures)
        }
        for failure in result.tagFailures { logTagFailure(failure) }
        MidgarLog.info(
            "Get Info saved \(edit.fields.rawValue) on \(result.paths.count) of \(ids.count) songs, "
                + "times \(times != nil), tag failures \(result.tagFailures.count)",
            category: .content
        )
        let tracks = await publish(
            paths: result.paths, albumChanged: year != nil || genre != nil, timesChanged: times != nil, session: session
        )
        return Outcome(tracks: tracks, tagFailures: result.tagFailures.map { tagWriteFailure($0) })
    }

    /// Forgets every detail set by hand on the sheet's songs and writes the original tag values back into each local
    /// FLAC file.
    @discardableResult
    static func revert(_ session: Session) async throws -> Outcome {
        let ids = session.trackIDs
        let libraryRoot = LibraryPaths.root
        let result = try await Writer.shared.run { () -> (paths: [String], tagFailures: [TrackTagWriteFailure]) in
            let reverted = try DatabaseManager.shared.revertTrackInfo(trackIDs: ids)
            let failures = TrackTagWriter.applyRevert(reverted.restored, libraryRoot: libraryRoot)
            return (paths: reverted.paths, tagFailures: failures)
        }
        for failure in result.tagFailures { logTagFailure(failure) }
        MidgarLog.info(
            "Get Info reverted \(result.paths.count) songs, tag failures \(result.tagFailures.count)",
            category: .content
        )
        let tracks = await publish(paths: result.paths, albumChanged: false, timesChanged: false, session: session)
        return Outcome(tracks: tracks, tagFailures: result.tagFailures.map { tagWriteFailure($0) })
    }

    /// Carries saves and reverts out one after another, in the order they were asked for. Two that reach the same song
    /// would otherwise each start from the file as it was, and the one that ends last would undo the other.
    private actor Writer {
        static let shared = Writer()

        func run<Result: Sendable>(_ change: @Sendable () throws -> Result) rethrows -> Result {
            try change()
        }
    }

    private static func tagWriteFailure(_ failure: TrackTagWriteFailure) -> TagWriteFailure {
        TagWriteFailure(
            name: (failure.path as NSString).lastPathComponent,
            reason: tagFailureReason(failure.error)
        )
    }

    private static func tagFailureReason(_ error: FlacTagError) -> String {
        switch error {
        case .malformed: String(localized: "the file's tags are damaged")
        case .unreadable, .notFlac: String(localized: "the file couldn't be read")
        case .unwritable: String(localized: "the file couldn't be written")
        }
    }

    private static func logTagFailure(_ failure: TrackTagWriteFailure) {
        let code: MidgarSignal.FaultCode = switch failure.error {
        case .malformed: .corrupt
        case .notFlac: .unsupported
        case .unreadable, .unwritable: .unknown
        }
        MidgarLog.failure(
            .storage, code,
            "Get Info could not update tags in \(failure.path): \(failure.error)",
            category: .content
        )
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

    /// Puts edits another device made through Flaccy Server in front of the person, as a save here does: the library,
    /// the queue, Now Playing and every open page that shows the songs.
    static func adoptSynced(trackIDs: Set<Int64>, albumDetails: Bool) async {
        await Library.shared.reloadFromDatabase()
        SongVolumeStore.shared.reload()
        SongTimesStore.shared.reload()
        let tracks = Library.shared.allTracks
        let fresh = tracks.filter { $0.dbID.map(trackIDs.contains) ?? false }
        AudioPlayer.shared.adoptEditedTracks(Dictionary(fresh.map { ($0.fileURL, $0) }, uniquingKeysWith: { first, _ in first }))
        let urls = Set((albumDetails ? tracks : fresh).map(\.fileURL))
        NotificationCenter.default.post(name: didChange, object: nil, userInfo: [pathsKey: [String](), urlsKey: urls])
    }

    private static func publish(paths: [String], albumChanged: Bool, timesChanged: Bool, session: Session) async -> [Track] {
        if timesChanged { SongTimesStore.shared.reload() }
        guard !paths.isEmpty || albumChanged else { return session.tracks }
        let urls = Set(session.tracks.map(\.fileURL))
        let moving = await AlbumVolumeStore.shared.moving(files: urls)
        await Library.shared.reloadFromDatabase()
        SongVolumeStore.shared.reload()
        SongTimesStore.shared.reload()
        await AlbumVolumeStore.shared.carry(moving)
        let fresh = Library.shared.allTracks.filter { urls.contains($0.fileURL) }
        AudioPlayer.shared.adoptEditedTracks(Dictionary(fresh.map { ($0.fileURL, $0) }, uniquingKeysWith: { first, _ in first }))
        NotificationCenter.default.post(name: didChange, object: nil, userInfo: [pathsKey: paths, urlsKey: urls])
        return fresh
    }
}
