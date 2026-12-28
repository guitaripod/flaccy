import FlaccyCore
import FlaccyEngine
import Foundation

/// What the Song Volume sheet turns up or down: one song, or every song of an album.
@MainActor
enum SongVolumeSubject {
    case song(Track)
    case album(Album)

    /// What the sheet offers for a song: the song, and the album it is on when the library holds that.
    static func choices(for track: Track) -> [SongVolumeSubject] {
        [.song(track)] + (Library.shared.album(holding: track).map { [.album($0)] } ?? [])
    }

    /// Where the sheet opens from a badge that shows both levels together: on the album when only the album has one.
    static func startsOnAlbum(for track: Track) -> Bool {
        SongVolumeStore.shared.level(for: track) == 0 && AlbumVolumeStore.shared.level(for: track) != 0
    }

    /// The song's own volume and its album's, together, as the players' badges show them.
    static func total(for track: Track) -> Int {
        SoundCheck.combined(
            songGain: SongVolumeStore.shared.level(for: track), albumGain: AlbumVolumeStore.shared.level(for: track), soundCheck: 0
        )
    }

    /// Both levels of a song in words, for a badge's tooltip and VoiceOver.
    static func description(for track: Track) -> String {
        SongVolumeCopy.description(
            song: SongVolumeStore.shared.level(for: track), album: AlbumVolumeStore.shared.level(for: track)
        )
    }

    var isAlbum: Bool {
        if case .album = self { true } else { false }
    }

    var choiceTitle: String { isAlbum ? SongVolumeCopy.album : SongVolumeCopy.song }
    var heading: String { isAlbum ? SongVolumeCopy.albumTitle : SongVolumeCopy.title }
    var explanation: String { isAlbum ? SongVolumeCopy.albumExplanation : SongVolumeCopy.explanation }

    var name: String {
        switch self {
        case .song(let track): track.title
        case .album(let album): album.title
        }
    }

    var artist: String {
        switch self {
        case .song(let track): track.artist
        case .album(let album): album.artist
        }
    }

    var storedLevel: Int {
        switch self {
        case .song(let track): SongVolumeStore.shared.level(for: track)
        case .album(let album): AlbumVolumeStore.shared.level(for: album)
        }
    }

    var saveFailure: String {
        isAlbum ? SongVolumeCopy.albumSaveFailed(title: name) : SongVolumeCopy.saveFailed(title: name)
    }

    func accessibilityLevel(_ tenths: Int) -> String {
        isAlbum ? SongVolumeCopy.accessibilityAlbumLevel(tenths) : SongVolumeCopy.accessibilityLevel(tenths)
    }

    func preview(_ tenths: Int) {
        switch self {
        case .song(let track): SongVolumeStore.shared.preview(tenths, for: track)
        case .album(let album): AlbumVolumeStore.shared.preview(tenths, for: album)
        }
    }

    func save(_ tenths: Int) throws -> Int {
        switch self {
        case .song(let track): try SongVolumeStore.shared.set(tenths, for: track)
        case .album(let album): try AlbumVolumeStore.shared.set(tenths, for: album)
        }
    }
}
