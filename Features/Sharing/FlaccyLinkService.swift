import Foundation
import MidgarCore

/// How asking flaccy.link about a page ended: the page's entity, a page that
/// names no music any more, or no answer at all.
nonisolated enum FlaccyLinkLoad: Sendable {
    case found(FlaccyLinkEntity)
    case missing
    case unreachable
}

final class FlaccyLinkService {

    static let shared = FlaccyLinkService()

    private let client = FlaccyLinkClient()
    /// `NSCache` does its own locking, so the lookups may fill and read it from any thread.
    private nonisolated(unsafe) let cache = NSCache<NSString, CachedEntity>()

    private init() {
        cache.countLimit = 40
    }

    /// The page's entity, from the edge cache when the same link was opened
    /// before. Never throws: the sheet names the failure instead.
    nonisolated func load(_ link: FlaccyLink) async -> FlaccyLinkLoad {
        let key = link.apiURL.absoluteString as NSString
        if let hit = cache.object(forKey: key) {
            return .found(hit.entity)
        }
        do {
            let (data, response) = try await client.data(from: link.apiURL)
            guard let http = response as? HTTPURLResponse else { return .unreachable }
            if http.statusCode == 404 { return .missing }
            guard http.statusCode == 200 else {
                MidgarLog.notice("flaccy.link answered \(http.statusCode) for \(link.displayText)", category: .content)
                return .unreachable
            }
            let payload = try JSONDecoder().decode(Payload.self, from: data)
            cache.setObject(CachedEntity(entity: payload.entity), forKey: key)
            return .found(payload.entity)
        } catch {
            MidgarLog.notice("flaccy.link lookup failed for \(link.displayText): \(error.localizedDescription)", category: .content)
            return .unreachable
        }
    }

    private struct Payload: Decodable, Sendable {
        let entity: FlaccyLinkEntity
    }

    nonisolated private final class CachedEntity {
        let entity: FlaccyLinkEntity

        init(entity: FlaccyLinkEntity) {
            self.entity = entity
        }
    }
}
