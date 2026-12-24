import MidgarCore
#if DEBUG
import FlaccyCore
import FlaccyEngine
import Foundation

/// A Flaccy Server that nobody runs, so that a walk through the app can look at the screens of a connected one in every
/// language. A screen takes its answers from here when it is opened on `record`, and asks no network for any.
@MainActor
enum ServerPose {

    nonisolated static let id = "posed-server"
    nonisolated static let name = "Living Room"
    nonisolated static let songCount = 9_752

    static var record: RemoteServerRecord {
        RemoteServerRecord(
            id: id, name: name, baseURL: "http://100.64.0.7:4545", username: "flaccy", authKind: .apiKey,
            serverType: FlaccyServerLibrary.serverType, serverVersion: "1.7.1", addedAt: Date(), lastSyncedAt: Date(),
            looksUp: true
        )
    }

    static var status: SyncStatus { .upToDate(lastSyncedAt: Date().addingTimeInterval(-180)) }

    static var devices: [FlaccyServerDetailViewModel.DeviceRow] {
        let lately = [0, 7_200, 432_000].map { FlaccyServerDetailViewModel.lastSeen(Int64((Date().timeIntervalSince1970 - $0) * 1000)) }
        return [
            .init(id: "1", name: "iPhone Air", isCurrent: true, lastSeen: nil),
            .init(id: "2", name: "iPad mini", isCurrent: false, lastSeen: lately[0]),
            .init(id: "3", name: "MacBook Pro", isCurrent: false, lastSeen: lately[1]),
            .init(id: "4", name: "Studio PC", isCurrent: false, lastSeen: lately[2]),
        ]
    }

    static let lookups = FlaccyServerLookups(
        enabled: true, working: true, albums: .init(total: 812, found: 798, waiting: 9),
        artists: .init(total: 341, found: 322, waiting: 14), lyrics: .init(total: songCount, found: 8_410, waiting: 1_163)
    )

    /// What the sheet that moves songs to the server is showing.
    static var move = ServerMoveService.Phase.offer(offer)

    static let offer: ServerMoveOffer = {
        let pairs = (1...1_284).map { ServerMovePlan.Pair(local: "local/\($0)", server: "server/\($0)") }
        return ServerMoveOffer(
            serverID: id, serverName: name, pairs: pairs, duplicates: Array(pairs.prefix(12)),
            pairBytes: Dictionary(uniqueKeysWithValues: pairs.map { ($0.server, 31_400_000) }), duplicateBytes: 376_800_000,
            lovedServerPaths: Set(pairs.prefix(86).map(\.server)), staying: 37
        )
    }()

    /// What joining the server's library did.
    static var merged: ServerMergeSummary {
        var report = ServerMergeReport()
        report.playlistNames = ["Night Drive", "Slow Sunday", "Long Way Home"]
        report.lovesAdded = 12
        return ServerMergeSummary(report)!
    }

    static let moved = ServerMoveSummary(
        serverName: name, moved: 1_284, kept: 86, freedBytes: 37_900_000_000, notKept: 3, staying: 37
    )
}
#endif
