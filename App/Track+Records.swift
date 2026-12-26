import Foundation
import FlaccyCore
import FlaccyEngine

nonisolated extension Track {

    /// Where a stored path points: a song on a server becomes its `flaccy-remote` URL, any other
    /// path is resolved under the library folder.
    static func fileURL(forStoredPath path: String) -> URL {
        fileURL(of: RemoteTrackPath(path: path), storedAt: path)
    }

    private static func fileURL(of song: RemoteTrackPath?, storedAt path: String) -> URL {
        if let song { return song.assetURL }
        return LibraryPaths.root.appendingPathComponent(path, isDirectory: false)
    }

    /// The disc a row sits on: the disc its own album title names (the server
    /// files a release one disc per album), else the disc the server reported.
    /// A file in the library folder keeps the reported value; its path already
    /// carries the disc.
    private static func discNumber(of song: RemoteTrackPath?, albumTitle: String, reported: Int?) -> Int? {
        guard song != nil else { return reported }
        return LibraryHygiene.discMarker(inAlbumTitle: albumTitle)?.number ?? reported
    }

    static func from(record: TrackRecord, artwork: PlatformImage?) -> Track {
        let song = RemoteTrackPath(path: record.fileURL)
        let absoluteURL = fileURL(of: song, storedAt: record.fileURL)
        return Track(
            fileURL: absoluteURL,
            title: record.title,
            artist: record.artist,
            albumTitle: record.albumTitle,
            albumArtist: record.albumArtist,
            trackNumber: record.trackNumber,
            duration: record.duration,
            artwork: artwork,
            dbID: record.id,
            codec: record.codec,
            bitDepth: record.bitDepth,
            sampleRate: record.sampleRate,
            channels: record.channels,
            loved: record.loved,
            playCount: record.playCount,
            revision: record.revision,
            revisedAt: record.revisedAt,
            fileModifiedMs: record.fileModifiedMs,
            discNumber: discNumber(of: song, albumTitle: record.albumTitle, reported: record.discNumber)
        )
    }

    static func from(light record: LightTrackRecord, artwork: PlatformImage?) -> Track {
        let song = RemoteTrackPath(path: record.fileURL)
        let absoluteURL = fileURL(of: song, storedAt: record.fileURL)
        return Track(
            fileURL: absoluteURL,
            title: record.title,
            artist: record.artist,
            albumTitle: record.albumTitle,
            albumArtist: record.albumArtist,
            trackNumber: record.trackNumber,
            duration: record.duration,
            artwork: artwork,
            dbID: record.id,
            codec: record.codec,
            bitDepth: record.bitDepth,
            sampleRate: record.sampleRate,
            channels: record.channels,
            loved: record.loved,
            playCount: record.playCount,
            revision: record.revision,
            revisedAt: record.revisedAt,
            fileModifiedMs: record.fileModifiedMs,
            discNumber: discNumber(of: song, albumTitle: record.albumTitle, reported: record.discNumber)
        )
    }
}
