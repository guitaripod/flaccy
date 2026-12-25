import AppKit
import FlaccyCore

extension Notification.Name {
    static let flaccyRevealAlbum = Notification.Name("flaccy.mac.revealAlbum")
    static let flaccyRevealArtist = Notification.Name("flaccy.mac.revealArtist")
    static let flaccyRevealGenre = Notification.Name("flaccy.mac.revealGenre")
    static let flaccyRevealInDiscover = Notification.Name("flaccy.mac.revealInDiscover")
    static let flaccySearchQueryChanged = Notification.Name("flaccy.mac.searchQueryChanged")
    static let flaccyClearSearch = Notification.Name("flaccy.mac.clearSearch")
}

/// Notification-based navigation to detail surfaces so any component — menus,
/// the transport bar, detail cross-links — can reveal an album or artist
/// without holding a reference to the content router.
enum LibraryNavigator {

    enum Key {
        static let albumTitle = "albumTitle"
        static let artist = "artist"
        static let genre = "genre"
        static let mbid = "mbid"
        static let query = "query"
        static let trackPath = "trackPath"
        static let discovered = "discovered"
    }

    /// A page of Discover that is opened from elsewhere in the window.
    enum Discovered {
        case album(Discover.Album)
        case wall(DiscoverWall)
    }

    /// Reveals an album, and the song on it a link named, so the page opens on
    /// the line that was shared rather than at its first track.
    static func revealAlbum(title: String, artist: String, trackPath: String? = nil) {
        var info: [String: Any] = [Key.albumTitle: title, Key.artist: artist]
        if let trackPath { info[Key.trackPath] = trackPath }
        NotificationCenter.default.post(name: .flaccyRevealAlbum, object: nil, userInfo: info)
    }

    /// Reveals the album a song is filed under, or says the song has left the library.
    static func revealAlbum(of track: Track, in window: NSWindow?) {
        guard let album = album(of: track, in: window) else { return }
        revealAlbum(title: album.title, artist: album.artist)
    }

    /// The album a song is filed under. `window` says so when the song has left the library.
    static func album(of track: Track, in window: NSWindow?) -> Album? {
        if let album = Library.shared.album(holding: track) { return album }
        MacToast.show(
            String(localized: "This song is no longer in your library. Refresh the library to update the list."),
            style: .error, in: window
        )
        return nil
    }

    /// Opens an artist's page; `mbid` names the MusicBrainz artist when it is known.
    static func revealArtist(_ name: String, mbid: String? = nil) {
        var info: [String: Any] = [Key.artist: name]
        if let mbid { info[Key.mbid] = mbid }
        NotificationCenter.default.post(name: .flaccyRevealArtist, object: nil, userInfo: info)
    }

    /// Opens a genre's page, named by its `Genres.key`.
    static func revealGenre(key: String) {
        NotificationCenter.default.post(name: .flaccyRevealGenre, object: nil, userInfo: [Key.genre: key])
    }

    /// Goes to a section of the window.
    static func show(_ section: SidebarSection) {
        NotificationCenter.default.post(
            name: .flaccyShowSection, object: nil, userInfo: [SectionNotificationKey.section: section.rawValue]
        )
    }

    /// Goes to a section with the words in the search field, which are then looked for there.
    static func search(in section: SidebarSection) {
        NotificationCenter.default.post(
            name: .flaccyShowSection, object: nil, userInfo: [SectionNotificationKey.section: section.rawValue, SectionNotificationKey.isSearching: true]
        )
    }

    /// Opens a page of Discover, one of an album the library need not have among them.
    static func reveal(_ page: Discovered) {
        NotificationCenter.default.post(name: .flaccyRevealInDiscover, object: nil, userInfo: [Key.discovered: page])
    }
}

/// The single source of truth for the toolbar search query, broadcast to the
/// visible section so switching sections keeps the filter consistent.
enum LibrarySearchState {

    private(set) static var query = ""

    static func update(_ newQuery: String) {
        guard query != newQuery else { return }
        query = newQuery
        NotificationCenter.default.post(
            name: .flaccySearchQueryChanged,
            object: nil,
            userInfo: [LibraryNavigator.Key.query: newQuery]
        )
    }

    /// Asks the window to empty its search field, which then reports the empty
    /// query like any other edit, so the field and the state cannot disagree.
    static func requestClear() {
        NotificationCenter.default.post(name: .flaccyClearSearch, object: nil)
    }
}

nonisolated enum LibraryPathResolver {

    /// The library-root-relative path used as the track's identity in the
    /// database (playlists, loved state, playback restore all key on it).
    static func relativePath(for url: URL) -> String {
        LibraryPaths.relativePath(of: url)
    }
}

enum PlaybackFormat {

    static func duration(_ interval: TimeInterval) -> String {
        let total = Int(interval.rounded())
        let minutes = total / 60
        let seconds = total % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    static func songsAndMinutes(count: Int, totalSeconds: TimeInterval) -> String {
        HomeCopy.mixMeta(count: count, seconds: totalSeconds)
    }
}
