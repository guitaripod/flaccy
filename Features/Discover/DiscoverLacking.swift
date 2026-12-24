import FlaccyCore
import Foundation

/// The records of an artist that Discover knows and the library does not have, for the artist's own page. They are read from
/// the catalogue as this device keeps it, which asks nobody anything. The same on the iPhone, the iPad and the Mac.
final class DiscoverLacking {

    /// What the shelf is made of.
    struct Shelf {
        let world: Discover.World
        let person: Discover.Person
        let day: Discover.Day
        /// The artist, by place in the catalogue.
        let artist: Int
        /// The best first.
        let albums: [Int]
    }

    private let store: DiscoverStore
    private let name: String
    private let mbid: () -> String?
    private(set) var shelf: Shelf?
    private var reading: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    /// Called when the shelf holds other albums, or stands otherwise with the person.
    var onChange: () -> Void = {}

    /// `mbid` says the artist's MusicBrainz id once the page knows it, for the right one of two who share a name.
    init(artist name: String, mbid: @escaping () -> String?, store: DiscoverStore = .shared) {
        self.name = name
        self.mbid = mbid
        self.store = store
    }

    isolated deinit {
        reading?.cancel()
        observer.map(NotificationCenter.default.removeObserver)
    }

    /// Reads the catalogue for the page and stays with it: what the person wants, refuses or adds shows at once.
    func open() {
        guard reading == nil else { return show() }
        reading = Task { [weak self, store] in
            guard let borrower = self, await store.lend(to: borrower) != nil, !Task.isCancelled else { return }
            borrower.watch()
            borrower.show()
        }
    }

    private func watch() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: DiscoverStore.didChange, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.show() }
        }
    }

    private func show() {
        guard let world = store.edition?.world else { return }
        let person = store.person
        shelf = DiscoverLibrary.artist(world, named: name, id: mbid()).map { artist in
            Shelf(world: world, person: person, day: store.day, artist: artist, albums: Discover.Taste.lacking(world, person, of: artist))
        }
        onChange()
    }
}
