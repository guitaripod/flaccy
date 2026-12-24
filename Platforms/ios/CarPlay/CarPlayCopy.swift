import Foundation

/// Every word Flaccy shows in the car.
enum CarPlayCopy {
    static var home: String { String(localized: "Home") }
    static var albums: String { String(localized: "Albums") }
    static var artists: String { String(localized: "Artists") }
    static var playlists: String { String(localized: "Playlists") }
    static var upNext: String { String(localized: "Up Next") }
    static var shuffle: String { String(localized: "Shuffle") }
    static var shuffleAll: String { String(localized: "Shuffle All") }
    static var shuffleMyMusic: String { String(localized: "Shuffle My Music") }
    static var libraryRadio: String { String(localized: "Library Radio") }
    static var jumpBackIn: String { String(localized: "Jump Back In") }
    static var madeForYou: String { String(localized: "Made for You") }
    static var recentlyAdded: String { String(localized: "Recently Added") }
    static var smartPlaylist: String { String(localized: "Smart Playlist") }
    static var disc: String { String(localized: "Disc") }
    static var ok: String { String(localized: "OK") }
    static var nothingHereYet: String { String(localized: "Nothing here yet") }
    static var libraryEmpty: String { String(localized: "Your library is empty") }
    static var addMusicOnPhone: String { String(localized: "Add music in Flaccy on your iPhone, then play it here.") }
    static var gettingLibraryReady: String { String(localized: "Getting your library ready…") }
    static var noPlaylistsDetail: String { String(localized: "Playlists you make in Flaccy show up here.") }
    static var openOnPhoneToSeeWhy: String { String(localized: "Open Flaccy on your iPhone to see why.") }
    static var trialEnded: String { String(localized: "Your Flaccy trial has ended. Open Flaccy to keep listening.") }

    static func songs(_ count: Int) -> String { String(localized: "\(count) songs") }
    static func albums(_ count: Int) -> String { String(localized: "\(count) albums") }

    static func disc(_ number: Int) -> String { "\(disc) \(number.formatted())" }
}
