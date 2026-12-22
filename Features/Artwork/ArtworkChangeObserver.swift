import FlaccyCore
import Foundation

/// Keeps a surface listening for a changed cover for exactly as long as it
/// holds this object, so a view that goes away never leaves an observer behind.
@MainActor
final class ArtworkChangeObserver {

    private var token: NSObjectProtocol?

    init(_ handler: @escaping @MainActor (CoverChange) -> Void) {
        token = NotificationCenter.default.addObserver(
            forName: AlbumArtworkCache.didChangeNotification, object: nil, queue: .main
        ) { notification in
            let change = CoverChange(notification)
            MainActor.assumeIsolated { handler(change) }
        }
    }

    isolated deinit {
        if let token { NotificationCenter.default.removeObserver(token) }
    }
}
