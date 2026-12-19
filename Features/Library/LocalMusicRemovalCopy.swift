import FlaccyCore
import Foundation

/// The words of removing every song stored on this device, shared by iPhone, iPad and the Mac.
nonisolated enum LocalMusicRemovalCopy {

    private enum Device {
        case phone
        case pad
        case mac

        static var current: Device {
            #if os(macOS)
            .mac
            #else
            DeviceKind.isPad ? .pad : .phone
            #endif
        }
    }

    private static func number(_ count: Int) -> String {
        LibraryLoadPhaseCopy.number(count)
    }

    static var title: String {
        switch Device.current {
        case .phone: String(localized: "Remove All Music from This iPhone")
        case .pad: String(localized: "Remove All Music from This iPad")
        case .mac: String(localized: "Remove All Music from This Mac")
        }
    }

    static var rowTitle: String {
        String(localized: "Remove All Music\u{2026}")
    }

    static var rowFooter: String {
        String(localized: "Deletes every song stored here to free the room. Songs on servers, playlists and listening history stay.")
    }

    static func lead(songs: Int, bytes: Int64, toTrash: Bool) -> String {
        let size = RemoteCopy.byteText(bytes)
        if toTrash {
            return songs == 1
                ? String(localized: "1 song in your music folder, \(size), goes to the Trash and leaves your library.")
                : String(localized: "\(number(songs)) songs in your music folder, \(size), go to the Trash and leave your library.")
        }
        switch (Device.current, songs == 1) {
        case (.phone, true): return String(localized: "1 song stored on this iPhone, \(size), is deleted and leaves your library.")
        case (.phone, false): return String(localized: "\(number(songs)) songs stored on this iPhone, \(size), are deleted and leave your library.")
        case (.pad, true): return String(localized: "1 song stored on this iPad, \(size), is deleted and leaves your library.")
        case (.pad, false): return String(localized: "\(number(songs)) songs stored on this iPad, \(size), are deleted and leave your library.")
        case (.mac, true): return String(localized: "1 song stored on this Mac, \(size), is deleted and leaves your library.")
        case (.mac, false): return String(localized: "\(number(songs)) songs stored on this Mac, \(size), are deleted and leave your library.")
        }
    }

    static func onServer(songs: Int, server: String) -> String {
        songs == 1
            ? String(localized: "1 of them is also on \(server). Play it from \(server) first and it keeps its plays, love and playlist places.")
            : String(localized: "\(number(songs)) of them are also on \(server). Play them from \(server) first and they keep their plays, loves and playlist places.")
    }

    static func moveFirst(server: String) -> String {
        String(localized: "Play from \(server) First")
    }

    static func onlyHere(songs: Int) -> String {
        switch (Device.current, songs == 1) {
        case (.phone, true): return String(localized: "1 song is only on this iPhone and can\u{2019}t be brought back.")
        case (.phone, false): return String(localized: "\(number(songs)) songs are only on this iPhone and can\u{2019}t be brought back.")
        case (.pad, true): return String(localized: "1 song is only on this iPad and can\u{2019}t be brought back.")
        case (.pad, false): return String(localized: "\(number(songs)) songs are only on this iPad and can\u{2019}t be brought back.")
        case (.mac, true): return String(localized: "1 song is only on this Mac and can\u{2019}t be brought back.")
        case (.mac, false): return String(localized: "\(number(songs)) songs are only on this Mac and can\u{2019}t be brought back.")
        }
    }

    static var noServer: String {
        String(localized: "Copy any song you want to keep somewhere else first. Removed songs can\u{2019}t be brought back.")
    }

    static var downloadsTitle: String {
        String(localized: "Also Remove Downloads")
    }

    static func downloadsDetail(songs: Int, bytes: Int64) -> String {
        let size = RemoteCopy.byteText(bytes)
        return songs == 1
            ? String(localized: "1 server song kept for listening offline, \(size). It still streams.")
            : String(localized: "\(number(songs)) server songs kept for listening offline, \(size). They still stream.")
    }

    static var stays: String {
        String(localized: "Your playlists, listening history, songs on servers and settings stay.")
    }

    static func removeButton(songs: Int) -> String {
        songs == 1 ? String(localized: "Remove 1 Song") : String(localized: "Remove \(number(songs)) Songs")
    }

    static var removeDownloadsButton: String {
        RemoteCopy.removeAllDownloads
    }

    static func confirmTitle(songs: Int) -> String {
        songs == 1 ? String(localized: "Remove 1 song?") : String(localized: "Remove \(number(songs)) songs?")
    }

    static func confirmMessage(toTrash: Bool) -> String {
        toTrash
            ? String(localized: "The files go to the Trash.")
            : String(localized: "This can\u{2019}t be undone.")
    }

    static var confirmAction: String {
        String(localized: "Remove")
    }

    static var cancel: String {
        String(localized: "Cancel")
    }

    static var checking: String {
        String(localized: "Measuring your music\u{2026}")
    }

    static var removing: String {
        String(localized: "Removing music\u{2026}")
    }

    static func removed(songs: Int) -> String {
        songs == 1 ? String(localized: "Removed 1 song.") : String(localized: "Removed \(number(songs)) songs.")
    }

    /// The heading after a removal: the songs it took, or the downloads when it took only those.
    static func finishedHeading(_ summary: LocalMusicRemovalSummary) -> String {
        summary.songs > 0 || summary.downloadSongs == 0
            ? removed(songs: summary.songs)
            : RemoteCopy.downloadsRemoved(songs: summary.downloadSongs, bytes: summary.downloadBytes)
    }

    /// The lines under it: where the room went, and the downloads that went with the songs.
    static func summaryLines(_ summary: LocalMusicRemovalSummary) -> [String] {
        var lines: [String] = []
        if summary.songs > 0, summary.bytes > 0 {
            if summary.toTrash {
                lines.append(trashed(bytes: summary.bytes))
            } else {
                lines.append(summary.freeing ? freeing(bytes: summary.bytes) : freed(bytes: summary.bytes))
            }
        }
        if summary.songs > 0, summary.downloadSongs > 0 {
            lines.append(RemoteCopy.downloadsRemoved(songs: summary.downloadSongs, bytes: summary.downloadBytes))
        }
        return lines
    }

    static func freeing(bytes: Int64) -> String {
        String(localized: "Freeing \(RemoteCopy.byteText(bytes))\u{2026}")
    }

    static func freed(bytes: Int64) -> String {
        ServerMoveCopy.freed(bytes: bytes)
    }

    static func trashed(bytes: Int64) -> String {
        String(localized: "\(RemoteCopy.byteText(bytes)) went to the Trash.")
    }

    static func notRemoved(items: Int) -> String {
        #if os(macOS)
        items == 1
            ? String(localized: "1 item couldn\u{2019}t be removed. Try again, or remove it in Finder.")
            : String(localized: "\(number(items)) items couldn\u{2019}t be removed. Try again, or remove them in Finder.")
        #else
        items == 1
            ? String(localized: "1 item couldn\u{2019}t be removed. Try again, or remove it in the Files app.")
            : String(localized: "\(number(items)) items couldn\u{2019}t be removed. Try again, or remove them in the Files app.")
        #endif
    }

    static var nothing: String {
        switch Device.current {
        case .phone: String(localized: "No music is stored on this iPhone.")
        case .pad: String(localized: "No music is stored on this iPad.")
        case .mac: String(localized: "No music is stored on this Mac.")
        }
    }

    static var importing: String {
        String(localized: "Music is being added. Try again when the import finishes.")
    }

    static var moving: String {
        String(localized: "Songs are moving to a server. Try again when that finishes.")
    }

    static var folderOffline: String {
        String(localized: "Your music folder is offline. Connect it and try again.")
    }

    static var sharingMac: String {
        String(localized: "This Mac shares its library with your other devices. Turn off sharing in Servers to remove its music.")
    }

    static var failedTitle: String {
        String(localized: "Some music is still here")
    }

    static func leftAfterMove(songs: Int) -> String {
        songs == 1
            ? String(localized: "Remove the Song Left Here\u{2026}")
            : String(localized: "Remove the \(number(songs)) Songs Left Here\u{2026}")
    }
}
