import Foundation
import MidgarCore

/// Short links for shared charts, asked of flaccy.link once per chart and kept
/// for the session. The long link still opens the same page, so a share made
/// offline, or while the Worker is slow, carries that one instead of waiting.
actor ChartShortLinks {
    static let shared = ChartShortLinks()

    private var known: [URL: URL] = [:]
    private var pending: [URL: Task<URL?, Never>] = [:]
    private let client = FlaccyLinkClient()

    /// The short link for `long`, or `long` itself when it cannot be had.
    func url(for long: URL) async -> URL {
        if let short = known[long] { return short }
        let task = pending[long] ?? Task { [client] in
            do {
                return try await client.shortChartURL(for: long)
            } catch {
                MidgarLog.info("A chart link stayed long: \(error.localizedDescription)", category: .network)
                return nil
            }
        }
        pending[long] = task
        let short = await task.value
        pending[long] = nil
        if let short { known[long] = short }
        return short ?? long
    }
}
