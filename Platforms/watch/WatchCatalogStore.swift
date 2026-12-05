import FlaccyCore
import Foundation
import MidgarCore
import Observation

/// The phone's `WatchCatalog` as the watch keeps it: the details, levels and playlists of the songs sent here. The
/// receiver files each new one on its own queue; the library, the player and the playlist screens read this copy.
@MainActor
@Observable
final class WatchCatalogStore {

    static let shared = WatchCatalogStore()

    private(set) var catalog: WatchCatalog

    /// Invoked after a new catalog arrives, so the library lays the new details over its files and the player moves
    /// the queued songs to their new levels.
    @ObservationIgnored var onChange: (() -> Void)?

    private init() {
        catalog = Self.stored()?.catalog ?? .empty
    }

    func adopt(_ catalog: WatchCatalog) {
        guard catalog != self.catalog else { return }
        self.catalog = catalog
        onChange?()
    }

    /// Where the catalog is kept: beside the library, never inside the Documents folder the library is read from.
    nonisolated static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WatchCatalog.json")
    }

    /// The catalog on disk and its digest, nil before the phone sent one or when the file cannot be read.
    nonisolated static func stored() -> (catalog: WatchCatalog, digest: String)? {
        guard let data = try? Data(contentsOf: fileURL), let catalog = WatchCatalog.decoded(data) else { return nil }
        return (catalog, WatchCatalog.digest(of: data))
    }

    /// Files a catalog the phone sent and answers its digest; nil, leaving the old one in place, when the file is not
    /// a catalog or cannot be written. WatchConnectivity deletes the incoming file once delivery returns, so this
    /// runs before it does.
    nonisolated static func file(_ incoming: URL) -> (catalog: WatchCatalog, digest: String)? {
        guard let data = try? Data(contentsOf: incoming), let catalog = WatchCatalog.decoded(data) else {
            MidgarLog.error("Received a watch catalog that could not be read", category: .connectivity)
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            MidgarLog.error("Watch catalog could not be kept: \(error.localizedDescription)", category: .connectivity)
            return nil
        }
        return (catalog, WatchCatalog.digest(of: data))
    }
}
