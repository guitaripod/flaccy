import FlaccyCore
import FlaccyEngine
import Foundation

/// One line of the Song Volumes list on the iPhone and the Mac: an album or a song with a volume of its own.
@MainActor
struct AdjustedVolume {

    let subject: SongVolumeSubject
    let tenths: Int

    /// Every album, then every song, of the library that has a volume of its own.
    static func all() -> [AdjustedVolume] {
        AlbumVolumeStore.shared.adjustedAlbums().map { AdjustedVolume(subject: .album($0.album), tenths: $0.tenths) }
            + SongVolumeStore.shared.adjustedSongs(in: Library.shared.allTracks).map { AdjustedVolume(subject: .song($0.track), tenths: $0.tenths) }
    }

    /// What tells one line from another.
    var id: String {
        switch subject {
        case .song(let track): "song \(track.fileURL.absoluteString)"
        case .album(let album): "album \(album.id)"
        }
    }

    /// The artist, after the word Album for an album.
    var detail: String {
        subject.isAlbum ? [SongVolumeCopy.album, subject.artist].joinedByDots() : subject.artist
    }

    /// Puts all of `volumes` back to 0 dB. False when the library database refused one.
    static func reset(_ volumes: [AdjustedVolume]) -> Bool {
        volumes.reduce(true) { done, volume in (try? volume.subject.save(0)) != nil && done }
    }
}
