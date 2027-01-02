import MidgarCore
#if DEBUG
import AppKit
import FlaccyCore
import FlaccyEngine
import FlaccyServerEmbed

/// `--shot-panel NAME` opens a sheet that no other drill reaches over the main window, posed without a server or a network,
/// and captures it, so that `scripts/mac-layout-walk.py` can look at it in every language. A popover comes as a sheet too:
/// its words and its size are the same.
@MainActor
enum DebugPanelDrive {

    enum Panel: String, CaseIterable {
        case addServer = "add-server"
        case removeLocalMusic = "remove-local-music"
        case hiddenSongs = "hidden-songs"
        case usageCounts = "usage-counts"
        case mergeSummary = "merge-summary"
        case serverDetail = "server-detail"
        case serverMove = "server-move"
        case serverMoving = "server-moving"
        case serverMoved = "server-moved"
        case addDevice = "add-device"
        case timingNote = "timing-note"
        case equalizerImport = "equalizer-import"
        case equalizerImported = "equalizer-imported"
        case equalizerQuick = "equalizer-quick"
    }

    static func runIfRequested(window: NSWindow?) {
        guard let name = DebugDrive.value(after: "--shot-panel") else { return }
        guard let panel = Panel(rawValue: name) else {
            let names = Panel.allCases.map(\.rawValue).joined(separator: ", ")
            MidgarLog.error("DebugDrive: no panel is called \(name), only \(names)", category: .general)
            return
        }
        Task {
            try? await Task.sleep(for: .seconds(3))
            show(panel, over: window)
            try? await Task.sleep(for: .seconds(3))
            DebugDrive.captureSheet(of: window, name: "flaccy-shot-panel-\(name)")
        }
    }

    /// Presents the panel over the window, dark where the app keeps it dark whatever the system wears.
    private static func show(_ panel: Panel, over window: NSWindow?) {
        window?.contentViewController?.presentAsSheet(controller(for: panel))
        guard panel == .equalizerQuick else { return }
        window?.attachedSheet?.appearance = MacEqualizerQuickPanel.popover().appearance
    }

    private static func controller(for panel: Panel) -> NSViewController {
        switch panel {
        case .addServer: return AddServerPanelViewController(servers: RemoteServersViewModel())
        case .removeLocalMusic: return RemoveLocalMusicPanelViewController()
        case .hiddenSongs:
            let paths = Library.shared.allTracks.suffix(3).map { LibraryPaths.relativePath(of: $0.fileURL) }
            if HiddenSongs.all().isEmpty { _ = try? DatabaseManager.shared.hideSongs(fileURLs: paths) }
            return HiddenSongsPanelViewController()
        case .usageCounts: return MacUsageCountsPanelViewController()
        case .mergeSummary: return ServerMergeSummaryPanelViewController(summary: ServerPose.merged)
        case .serverDetail: return FlaccyServerDetailPanelViewController(record: ServerPose.record)
        case .serverMove: return move(.offer(ServerPose.offer))
        case .serverMoving: return move(.moving(done: 412, total: ServerPose.offer.songs))
        case .serverMoved: return move(.finished(ServerPose.moved))
        case .addDevice: return AddDevicePanelViewController(sharing: PosedServerHost.sharing())
        case .timingNote: return TimingNoteViewController(kind: .lineByLine)
        case .equalizerImport: return MacEqualizerImportViewController(accent: .flaccyAccent)
        case .equalizerImported: return MacEqualizerImportViewController(accent: .flaccyAccent, initialText: autoEqSample)
        case .equalizerQuick: return MacEqualizerQuickPanel()
        }
    }

    private static let autoEqSample = """
        Preamp: -6.4 dB
        Filter 1: ON LSC Fc 105 Hz Gain 5.5 dB Q 0.70
        Filter 2: ON PK Fc 8800 Hz Gain 3.6 dB Q 1.42
        Filter 3: ON PK Fc 2100 Hz Gain -2.8 dB Q 1.10
        """

    private static func move(_ phase: ServerMoveService.Phase) -> NSViewController {
        ServerPose.move = phase
        return ServerMovePanelViewController(serverID: ServerPose.id)
    }
}

/// A library server that says it runs and listens to nobody.
nonisolated private struct PosedServerHost: ServerHosting, SharedFolderAccess, ThisMacEnrolling {

    @MainActor
    static func sharing() -> LibrarySharing {
        let pose = PosedServerHost()
        let sharing = LibrarySharing(
            host: pose, folder: pose, enroller: pose, defaults: UserDefaults(suiteName: "flaccy.posed-server") ?? .standard,
            machineName: { ServerPose.name }, isPortFree: { _ in true }
        )
        sharing.setEnabled(true)
        return sharing
    }

    func start(
        musicFolder: URL, name: String, dataDirectory: URL, logDirectory: URL, port: UInt16, lan: Bool, lanName: String?
    ) throws -> ServerHostStatus {
        try status()
    }

    func stop() throws {}

    func status() throws -> ServerHostStatus {
        try JSONDecoder().decode(ServerHostStatus.self, from: Data("""
            {"state": "running", "addresses": ["127.0.0.1:4545", "100.64.0.7:4545"], "urls": ["http://100.64.0.7:4545"],
             "deviceCount": 3, "songCount": \(ServerPose.songCount), "version": "1.7.1"}
            """.utf8))
    }

    func enroll(user: String?) throws -> ServerEnrollment {
        let expiry = ISO8601DateFormatter().string(from: Date().addingTimeInterval(600))
        return try JSONDecoder().decode(ServerEnrollment.self, from: Data("""
            {"link": "flaccy://server?url=http://100.64.0.7:4545&code=ABCD-EFGH-JKLM-NPQR-STUV-WX",
             "code": "ABCD-EFGH-JKLM-NPQR-STUV-WX", "url": "http://100.64.0.7:4545", "user": "flaccy", "expiresAt": "\(expiry)",
             "alternates": []}
            """.utf8))
    }

    func open() -> SharedFolder? {
        SharedFolder(url: URL(fileURLWithPath: NSTemporaryDirectory()), release: {})
    }

    func needsEnrolling(with server: URL) -> Bool { false }

    func enroll(with server: URL, code: String, serverName: String) async throws {}
}
#endif
