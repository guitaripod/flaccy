import MidgarCore
#if DEBUG
import AppKit
import FlaccyCore
import FlaccyEngine

/// Captures smart playlists on the Mac for a look: `--shot-smart-playlist page|editor|list` makes "Late Night
/// Favorites" over the demo library (the hero artist, anything ambient, 2020 to 2024, the 25 most played) and writes
/// `flaccy-shot-smart-<mode>.png` to the app's temporary folder.
enum DebugSmartPlaylistDrive {

    static func runIfRequested(window: NSWindow?) {
        guard let mode = DebugDrive.value(after: "--shot-smart-playlist") else { return }
        Task { await shoot(mode: mode, window: window) }
    }

    private static func shoot(mode: String, window: NSWindow?) async {
        var attempts = 0
        while Library.shared.albums.isEmpty, attempts < 40 {
            try? await Task.sleep(for: .milliseconds(500))
            attempts += 1
        }
        DebugDrive.seedDemoPlaylists()
        guard let record = demoPlaylist(), let id = record.id else {
            MidgarLog.error("DebugDrive: the smart playlist could not be made", category: .general)
            return
        }
        NotificationCenter.default.post(
            name: .flaccyShowSection, object: nil,
            userInfo: [SectionNotificationKey.section: SidebarSection.playlists.rawValue]
        )
        try? await Task.sleep(for: .seconds(1.5))
        switch mode {
        case "editor":
            MacSmartPlaylistEditor.present(editing: record, in: window)
            try? await Task.sleep(for: .seconds(2))
            DebugDrive.captureSheet(of: window, name: "flaccy-shot-smart-editor")
        case "list":
            try? await Task.sleep(for: .seconds(1))
            DebugDrive.capture(window: window, name: "flaccy-shot-smart-list")
        default:
            DebugDrive.findStack(window: window)?.push(MacSmartPlaylistViewController(playlistID: id, name: record.name))
            try? await Task.sleep(for: .seconds(2.5))
            DebugDrive.capture(window: window, name: "flaccy-shot-smart-page")
        }
    }

    private static func demoPlaylist() -> SmartPlaylistRecord? {
        let name = "Late Night Favorites"
        let db = DatabaseManager.shared
        if let existing = ((try? db.fetchSmartPlaylists()) ?? []).first(where: { $0.name == name }) { return existing }
        let artist = Library.shared.albums.first?.artist ?? ""
        let rules = SmartPlaylistRules(
            match: .any,
            conditions: [
                SmartCondition(field: .artist, op: .is, text: artist),
                SmartCondition(field: .genre, op: .contains, text: "Ambient"),
                SmartCondition(field: .year, op: .between, number: 2020, upper: 2024),
            ],
            limit: SmartLimit(count: 25, unit: .songs, by: .mostPlayed)
        )
        return try? db.createSmartPlaylist(name: name, rules: rules)
    }
}
#endif
