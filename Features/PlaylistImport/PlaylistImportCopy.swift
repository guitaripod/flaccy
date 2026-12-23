import FlaccyCore
import FlaccyEngine
import Foundation

/// What Flaccy says about the playlists it made from other players' files, the same on iPhone, iPad and Mac. Linux says it
/// in `linux/src/ui/playlist_import.rs`.
enum PlaylistImportCopy {

    /// A line in passing, for an import with nothing left to do.
    struct Toast: Equatable {

        enum Kind {
            case added
            case nothingNew
            case failed
        }

        let message: String
        let kind: Kind
    }

    /// Something to read and close, with the songs it is about to take along.
    struct Notice: Equatable {
        let title: String
        let message: String
        var songs: [String] = []
    }

    private static let songsShown = 5

    static var menuTitle: String { String(localized: "Import Playlist\u{2026}") }
    static var copyList: String { String(localized: "Copy List") }

    /// What to say in passing, or nil when a notice says it all.
    static func toast(_ report: PlaylistImporter.Report) -> Toast? {
        guard report.unsaved.isEmpty else {
            let names = report.unsaved.formatted(.list(type: .and))
            return Toast(
                message: String(localized: "Couldn't create \u{201C}\(names)\u{201D} \u{2014} the library database couldn't be written. Check free disk space and try again."),
                kind: .failed
            )
        }
        guard notices(report).isEmpty, let playlist = report.saved.first else { return nil }
        if report.saved.count > 1 {
            return Toast(message: String(localized: "Imported \(report.saved.count) playlists"), kind: .added)
        }
        guard playlist.added > 0 else { return Toast(message: PlaylistCopy.alreadyIn(playlist.name), kind: .nothingNew) }
        return Toast(message: PlaylistCopy.added(playlist.added, to: playlist.name), kind: .added)
    }

    /// What there is to read, one after the other.
    static func notices(_ report: PlaylistImporter.Report) -> [Notice] {
        var notices: [Notice] = []
        if !report.unopened.isEmpty {
            notices.append(unread(report.unopened, because: String(
                localized: "Check the connection to the iCloud folder, network share or drive, then import again."
            )))
        }
        if !report.unreadable.isEmpty {
            notices.append(unread(report.unreadable, because: String(
                localized: "Flaccy found no songs inside. In the other app, export as M3U, M3U8 or PLS, then import again."
            )))
        }
        if !report.missing.isEmpty { notices.append(missing(report.missing)) }
        return notices
    }

    private static func unread(_ files: [String], because message: String) -> Notice {
        Notice(title: String(localized: "Can\u{2019}t read \u{201C}\(files.formatted(.list(type: .and)))\u{201D}"), message: message)
    }

    /// Names the first of the songs, all of them when only one would be left out.
    private static func missing(_ songs: [String]) -> Notice {
        let shown = songs.count == songsShown + 1 ? songs.count : songsShown
        var lines = Array(songs.prefix(shown))
        if songs.count > shown { lines.append(String(localized: "\u{2026}and \(songs.count - shown) more")) }
        lines += ["", String(localized: "Add the music to Flaccy, then import again to fill in the gaps.")]
        return Notice(
            title: String(localized: "\(songs.count) songs aren\u{2019}t in your library"),
            message: lines.joined(separator: "\n"), songs: songs
        )
    }
}
