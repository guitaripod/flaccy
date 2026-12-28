import FlaccyCore
import Foundation

/// Every word a song's and an album's own volume says, written once for the iPhone and the Mac.
enum SongVolumeCopy {

    static var title: String { String(localized: "Song Volume") }
    static var menuTitle: String { String(localized: "Song Volume…") }
    static var explanation: String {
        String(localized: "Plays this song louder or quieter on every Flaccy you sync with your Flaccy Server. A raised song is held back from clipping.")
    }
    static var albumTitle: String { String(localized: "Album Volume") }
    static var albumMenuTitle: String { String(localized: "Album Volume…") }
    static var albumExplanation: String {
        String(localized: "Plays every song on this album louder or quieter, on top of each song’s own volume, on every Flaccy you sync with your Flaccy Server.")
    }
    static var song: String { String(localized: "Song") }
    static var album: String { String(localized: "Album") }
    static var reset: String { String(localized: "Reset to 0 dB") }
    static var louder: String { String(localized: "Louder by 0.5 dB") }
    static var quieter: String { String(localized: "Quieter by 0.5 dB") }
    static var songLouder: String { String(localized: "Song Louder") }
    static var songQuieter: String { String(localized: "Song Quieter") }

    static func level(_ tenths: Int) -> String {
        String(localized: "\(SongGain.number(tenths)) dB")
    }

    static func accessibilityLevel(_ tenths: Int) -> String {
        String(localized: "Song volume \(level(tenths))")
    }

    static func accessibilityAlbumLevel(_ tenths: Int) -> String {
        String(localized: "Album volume \(level(tenths))")
    }

    /// What moves a song, in words: "Song volume −2 dB · Album volume +3 dB". Empty when nothing does.
    static func description(song: Int, album: Int) -> String {
        [song == 0 ? nil : accessibilityLevel(song), album == 0 ? nil : accessibilityAlbumLevel(album)]
            .compactMap { $0 }.joinedByDots()
    }

    static func albumSaveFailed(title: String) -> String {
        String(localized: "Couldn’t save the volume of “\(title)”. The library database refused the change, so the album keeps its previous level. Try again.")
    }

    static func saveFailed(title: String) -> String {
        String(localized: "Couldn’t save the volume of “\(title)”. The library database refused the change, so the song keeps its previous level. Try again.")
    }
}
