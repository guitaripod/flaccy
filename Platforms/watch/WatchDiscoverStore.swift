import FlaccyCore
import Foundation
import Observation

/// Discover as the watch has it: what the phone last sent, and what was asked for here since. It is kept between launches, so
/// every morning of the week finds its album with the phone near or not.
@MainActor
@Observable
final class WatchDiscoverStore {

    static let shared = WatchDiscoverStore()

    private static let key = "flaccy.discover.wrists"

    private var wrists: Discover.Wrists?

    private init() {
        wrists = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Discover.Wrists.self, from: $0) }
    }

    /// The album of the day it is now.
    var today: Discover.Leaf? {
        wrists?.wrist.today(at: .now, secondsFromGMT: TimeZone.current.secondsFromGMT())
    }

    var trending: [Discover.Leaf] { wrists?.wrist.trending ?? [] }

    func place(of album: Discover.Leaf) -> Discover.Place {
        wrists?.place(of: album.id) ?? .none
    }

    func take(_ wrist: Discover.Wrist) {
        var next = wrists ?? Discover.Wrists(wrist)
        next.take(wrist)
        keep(next)
        Task { await WatchCovers.shared.keep(only: (wrist.week + wrist.trending).map(\.art)) }
    }

    /// Puts an album on the Wantlist or takes it off again. The watch shows it at once and the phone hears of it.
    func want(_ album: Discover.Leaf, _ isWanted: Bool) {
        guard var next = wrists else { return }
        next.wish(Discover.Wish(album: album, isWanted: isWanted))
        keep(next)
        tellThePhone()
    }

    /// Sends what the phone has not confirmed yet, which it takes once however often it comes.
    func tellThePhone() {
        guard let unheard = wrists?.unheard, !unheard.isEmpty else { return }
        WatchSyncReceiver.shared.tellPhone(unheard)
    }

    #if targetEnvironment(simulator)
    /// Shows an invented week for this launch and keeps none of it.
    func pose(_ wrist: Discover.Wrist) { wrists = Discover.Wrists(wrist) }
    #endif

    private func keep(_ next: Discover.Wrists) {
        guard next != wrists else { return }
        wrists = next
        UserDefaults.standard.set(try? JSONEncoder().encode(next), forKey: Self.key)
    }
}
