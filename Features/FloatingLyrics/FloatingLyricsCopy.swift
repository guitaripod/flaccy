import Foundation

/// The words around the floating lyrics on every Apple client.
nonisolated enum FloatingLyricsCopy {

    static var title: String { String(localized: "Floating Lyrics") }
    static var opensWhenLeaving: String { String(localized: "Open When I Leave Flaccy") }
    static var letsClicksThrough: String { String(localized: "Let clicks through to what is behind") }
    static var ground: String { String(localized: "Window Background") }

    static var phoneFooter: String {
        String(localized: "Shows the words in a small window over other apps, and only for songs with timed lyrics. You can also open it yourself from the lyrics.")
    }

    static var macExplanation: String {
        String(localized: "Shows the words in a small window over other apps, and only for songs with timed lyrics. Once you close it, it stays closed until you open it again from the View menu or the lyrics.")
    }
}
