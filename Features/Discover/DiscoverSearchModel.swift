import FlaccyCore
import Foundation

/// Discover's search: the catalogue on the device answers with every letter, and Apple's store adds what the catalogue does
/// not hold once the typing rests. An older answer never replaces that of a newer question.
final class DiscoverSearchModel {

    struct Found {
        /// The catalogue the places below are of, `nil` until one has answered.
        fileprivate(set) var edition: DiscoverEdition?
        var artists: [Int] = []
        var albums: [Int] = []
        /// Albums only Apple's store has.
        var elsewhere: [Discover.Album] = []

        var world: Discover.World? { edition?.world }
        var isEmpty: Bool { artists.isEmpty && albums.isEmpty && elsewhere.isEmpty }
    }

    private nonisolated static let mostArtists = 12
    private nonisolated static let mostAlbums = 60
    private static let rest: Duration = .milliseconds(300)
    private static let recentKey = "flaccy.discover.searches"
    private static let mostRecent = 10

    private let store: DiscoverStore
    private let samples: DiscoverSamples
    private let defaults: UserDefaults
    private(set) var text = ""
    private(set) var found = Found()
    /// Whether Apple's store has still to answer.
    private(set) var isAsking = false
    private var searching: Task<Void, Never>?
    private var answering: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    var onChange: () -> Void = {}

    init(store: DiscoverStore = .shared, samples: DiscoverSamples = .shared, defaults: UserDefaults = .standard) {
        self.store = store
        self.samples = samples
        self.defaults = defaults
        observer = NotificationCenter.default.addObserver(forName: DiscoverStore.didChange, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.askTheNewCatalogue() }
        }
    }

    isolated deinit {
        searching?.cancel()
        answering?.cancel()
        observer.map(NotificationCenter.default.removeObserver)
    }

    /// Has a catalogue that came in since the last answer say what it finds.
    private func askTheNewCatalogue() {
        guard !text.isEmpty, let edition = store.edition, edition.id != found.edition?.id else { return }
        answering?.cancel()
        answering = Task { [text] in await answerFromHere(text) }
    }

    var person: Discover.Person { store.person }
    var day: Discover.Day { store.day }

    func standing(of album: Discover.Album) -> Discover.Place {
        store.standing(of: album)
    }

    func search(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != self.text else { return }
        self.text = text
        searching?.cancel()
        answering?.cancel()
        guard !text.isEmpty else {
            (found, isAsking) = (Found(), false)
            onChange()
            return
        }
        isAsking = true
        searching = Task {
            await answerFromHere(text)
            try? await Task.sleep(for: Self.rest)
            guard !Task.isCancelled else { return }
            await answerFromTheStore(text)
        }
    }

    private func answerFromHere(_ text: String) async {
        guard let edition = store.edition, let finder = await store.search(), !Task.isCancelled else { return }
        let here = await Self.find(text, finder, edition.world)
        guard !Task.isCancelled, edition.id == store.edition?.id else { return }
        found = Found(edition: edition, artists: here.artists, albums: here.albums, elsewhere: found.elsewhere.filter { Self.answers($0, text) })
        onChange()
    }

    @concurrent
    private static func find(_ text: String, _ finder: Discover.Finder, _ world: Discover.World) async -> Discover.Finder.Found {
        finder.found(world, text, artists: mostArtists, albums: mostAlbums)
    }

    private func answerFromTheStore(_ text: String) async {
        let albums = await samples.albums(for: text) ?? []
        guard !Task.isCancelled else { return }
        found.elsewhere = albums.filter { album in
            store.edition.map { DiscoverLibrary.find($0.world, title: album.title, credit: album.credit, year: album.year) == nil } ?? true
        }
        isAsking = false
        onChange()
    }

    /// Whether what the store said to an earlier question still answers this one, so its rows do not blink between letters.
    private static func answers(_ album: Discover.Album, _ text: String) -> Bool {
        LibrarySearch.Query(text).matches(haystack: LibrarySearch.haystack([album.title, album.credit]))
    }

    var recent: [String] {
        defaults.stringArray(forKey: Self.recentKey) ?? []
    }

    /// Remembers what was searched for once a result of it is opened.
    func remember() {
        guard !text.isEmpty else { return }
        let others = recent.filter { $0.caseInsensitiveCompare(text) != .orderedSame }
        defaults.set(Array(([text] + others).prefix(Self.mostRecent)), forKey: Self.recentKey)
    }

    func forgetRecent() {
        defaults.removeObject(forKey: Self.recentKey)
        onChange()
    }
}
