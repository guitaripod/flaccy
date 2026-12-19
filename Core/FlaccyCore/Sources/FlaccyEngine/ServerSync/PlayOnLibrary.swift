import FlaccyCore
import Foundation
import GRDB
import MidgarCore

/// Names the songs of a queue for another device, and finds the songs another device named in this library
/// (docs/server/PROTOCOL.md section 9.1), with the song keys and the resolution ladder of the sync.
public enum PlayOnLibrary {

    /// The Play On song for each track, in order, read in one transaction; nil for a track that cannot be named, which the
    /// caller leaves out of what it sends. A track the database does not hold is named by its own tags.
    public nonisolated static func songs(for tracks: [Track], libraryRoot: URL) -> [PlayOnSong?] {
        let paths = tracks.map { PlaybackEngine.libraryPath(of: $0, libraryRoot: libraryRoot) }
        do {
            return try DatabaseManager.shared.dbQueue.read { db in
                try zip(tracks, paths).map { track, path in
                    if let ref = try SyncSongRefs.ref(db, fileURL: path) { return song(from: ref) }
                    return songFromTags(of: track)
                }
            }
        } catch {
            MidgarLog.error("Naming \(tracks.count) songs for Play On failed: \(error.localizedDescription)", category: .sync)
            return tracks.map(songFromTags)
        }
    }

    /// The library row each song names here, or nil for a song this library lacks, by the sync's ladder without the
    /// fingerprint: MusicBrainz id, song key with album and duration, song key alone, then the relative path, a copy on this
    /// device before a server's. `refreshingKeys` first brings the song key index level with the library, which a move needs
    /// and a glance at another device's queue does not.
    public nonisolated static func records(for songs: [PlayOnSong], refreshingKeys: Bool) -> [TrackRecord?] {
        guard !songs.isEmpty else { return [] }
        let database = DatabaseManager.shared
        if refreshingKeys {
            do {
                try SyncSongRefs.refreshIndex(database)
            } catch {
                MidgarLog.error("Refreshing song keys for Play On failed: \(error.localizedDescription)", category: .sync)
            }
        }
        do {
            let paths = try database.dbQueue.read { db in
                let resolver = SyncSongResolver(db: db)
                return try songs.map { try resolver.resolve(ref(from: $0)) }
            }
            let byPath = try database.fetchTracks(byRelativePaths: paths.compactMap(\.self))
            return paths.map { $0.flatMap { byPath[$0] } }
        } catch {
            MidgarLog.error("Finding \(songs.count) Play On songs failed: \(error.localizedDescription)", category: .sync)
            return songs.map { _ in nil }
        }
    }

    private nonisolated static func song(from ref: ServerSongRef) -> PlayOnSong {
        PlayOnSong(
            songKey: ref.songKey, title: ref.title, artist: ref.artist, album: ref.album, durationMs: ref.durationMs, mbid: ref.mbid,
            albumKey: ref.albumKey, relPath: ref.relPath
        )
    }

    private nonisolated static func ref(from song: PlayOnSong) -> ServerSongRef {
        ServerSongRef(
            songKey: song.songKey, title: song.title, artist: song.artist, album: song.album, durationMs: song.durationMs,
            mbid: song.mbid, albumKey: song.albumKey, relPath: song.relPath
        )
    }

    /// Names a track by its title, artist and album, for one the database does not hold.
    private nonisolated static func songFromTags(of track: Track) -> PlayOnSong? {
        guard var ref = try? SyncSongRefs.ref(title: track.title, artist: track.artist, album: track.albumTitle) else { return nil }
        ref.durationMs = Int64((track.duration * 1000).rounded())
        return song(from: ref)
    }
}
