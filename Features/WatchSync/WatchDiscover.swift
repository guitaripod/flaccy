import FlaccyCore
import Foundation

/// What the watch is told of Discover: the albums picked ahead for Home, and those trending. The latter are taken down whenever
/// a whole catalogue is in hand, for they are asked for when it is not.
final class WatchDiscover {

    private static let trendingKey = "flaccy.discover.watchTrending"

    private let store: DiscoverStore
    private let library: LibraryProviding
    private let defaults: UserDefaults
    private var observers: [NSObjectProtocol] = []

    init(store: DiscoverStore = .shared, library: LibraryProviding = Library.shared, defaults: UserDefaults = .standard) {
        self.store = store
        self.library = library
        self.defaults = defaults
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Calls `onChange` whenever there may be something else to tell.
    func follow(_ onChange: @escaping @MainActor @Sendable () -> Void) {
        let names = [DiscoverStore.didChange, DiscoverStore.leafDidChange, WantlistService.didChange, Library.didUpdateNotification]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.takeDownTrending()
                    onChange()
                }
            }
        }
    }

    /// `nil` before there is anything to show, and while the library that says what is owned is still being read.
    var wrist: Discover.Wrist? {
        let (week, trending) = (store.week, trending)
        guard library.hasSettledFirstLoad, !library.isListingPartial, !week.isEmpty || !trending.isEmpty else { return nil }
        return Discover.Wrist(week: week, trending: trending, places: store.standings(of: (week + trending).map(\.album)))
    }

    /// Does what was asked for on the watch.
    func fulfil(_ wish: Discover.Wish) {
        store.want(wish.album.album, wish.isWanted)
    }

    private var trending: [Discover.Leaf] {
        defaults.data(forKey: Self.trendingKey).flatMap { try? JSONDecoder().decode([Discover.Leaf].self, from: $0) } ?? []
    }

    private func takeDownTrending() {
        guard let edition = store.edition, edition.isWhole else { return }
        let fresh = Discover.Wrist.trending(in: edition.world)
        if fresh != trending { defaults.set(try? JSONEncoder().encode(fresh), forKey: Self.trendingKey) }
    }
}
