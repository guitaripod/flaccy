import FlaccyCore
import Foundation

/// The words of the sheet that changes what stands behind Now Playing.
enum PlayerBackdropCopy {

    static var menuTitle: String { String(localized: "Change Background…") }
    static var title: String { String(localized: "Player Background") }
    static var scopeTitle: String { String(localized: "Show This Background For") }
    static var automatic: String { String(localized: "Automatic") }
    static var colors: String { String(localized: "Cover Colors") }
    static var photos: String { String(localized: "Photos") }
    static var search: String { String(localized: "Search for pictures") }
    static var strength: String { String(localized: "Picture Strength") }
    static var opensPage: String { String(localized: "Opens the page the picture comes from") }
    static var nothing: String { String(localized: "No pictures found. Try other words, or choose one from Photos.") }
    static var unreachable: String { String(localized: "Couldn't search for pictures. Check your connection and try again.") }
    static var notLoaded: String { String(localized: "Couldn't load that picture. Check your connection and try another.") }
    static var unreadable: String { String(localized: "That file couldn't be read as an image.") }
    static var notSaved: String { String(localized: "Couldn't save the background. Free up some space and try again.") }

    static func name(of scope: BackdropScope, for subject: BackdropSubject) -> String {
        switch scope {
        case .album: subject.album
        case .artist: subject.artist
        case .everything: String(localized: "Everything You Play")
        }
    }

    static func symbol(of scope: BackdropScope) -> String {
        switch scope {
        case .album: "square.stack"
        case .artist: "music.mic"
        case .everything: "infinity"
        }
    }
}
