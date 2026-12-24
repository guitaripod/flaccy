import FlaccyCore
import Foundation
import MidgarCore

/// Discover on this device: the catalogue as it stands today, what the person's own music says of it, and the album picked
/// for the day. Every screen of Discover reads it, and it reads the network only when one of them is open.
final class DiscoverStore {

    static let shared = DiscoverStore()

    static let didChange = Notification.Name("DiscoverDidChange")

    /// How long an answer stands before the server is asked again.
    private static let standsFor: TimeInterval = 3 * 60 * 60
    /// How long the library is left to settle before it is held against the catalogue again.
    private static let settling: Duration = .milliseconds(800)

    private(set) var edition: DiscoverEdition?
    private(set) var person = Discover.Person()
    private(set) var day: Discover.Day
    /// The album of the day; none until the whole catalogue is in.
    private(set) var pick: Discover.Pick?
    /// Why the last question to the server came to nothing, `nil` once one is answered.
    private(set) var failure: DiscoverClient.Failure?

    private let files: DiscoverFiles
    private let memory: DiscoverMemory
    private let library: LibraryProviding
    private let country: String
    private let now: () -> Date
    private var askedAt: Date?
    private var reading: Task<Void, Never>?
    private var listening: Task<Void, Never>?
    private var finder: Task<Discover.Finder, Never>?
    private var observers: [NSObjectProtocol] = []

    init(
        files: DiscoverFiles = .shared, memory: DiscoverMemory = DiscoverMemory(), library: LibraryProviding = Library.shared,
        country: String? = nil, now: @escaping () -> Date = { Date() }
    ) {
        self.files = files
        self.memory = memory
        self.library = library
        self.country = country ?? Locale.current.region?.identifier.lowercased() ?? DiscoverEdition.otherCountry
        self.now = now
        day = Self.day(at: now())
    }

    /// Whether anything is still on its way: the page keeps its placeholders while it is.
    var isReading: Bool { reading != nil }

    /// Brings Discover up to date: what is kept at once, then whatever is newer. Called when a screen of it comes on, and
    /// with `anew` when the person asks.
    func open(anew: Bool = false) {
        watchTheLibrary()
        turnTheDay()
        guard reading == nil else { return }
        let isDue = askedAt.map { now().timeIntervalSince($0) >= Self.standsFor } ?? true
        guard anew || isDue || edition?.isWhole != true else { return }
        reading = Task {
            await read()
            reading = nil
            changed()
        }
    }

    /// Waits for what `open` began.
    func settle() async {
        await reading?.value
        await listening?.value
    }

    private func read() async {
        if edition == nil { await take(DiscoverEdition.kept(in: files, country: country)) }
        async let whole = renew(.catalog)
        async let ranked = renewCharts()
        let feed = await renew(.feed)
        let hasNews = await ranked || feed.hasNews
        if hasNews, edition?.isWhole != true { await take(DiscoverEdition.kept(in: files, country: country)) }
        let catalog = await whole
        if catalog.hasNews || (hasNews && edition?.isWhole == true) { await take(DiscoverEdition.kept(in: files, country: country)) }
        failure = catalog.failure ?? feed.failure
        if failure == nil { askedAt = now() }
    }

    private struct Renewal {
        var hasNews = false
        var failure: DiscoverClient.Failure?
    }

    private func renew(_ file: DiscoverClient.File) async -> Renewal {
        do {
            return Renewal(hasNews: try await files.renewed(file) != nil)
        } catch {
            MidgarLog.error("Discover could not read \(file.path): \(error)", category: .content)
            return Renewal(failure: error)
        }
    }

    /// The country's own charts, or those of another when Apple keeps none of it.
    private func renewCharts() async -> Bool {
        let own = await renew(.charts(country))
        guard !own.hasNews, own.failure == nil, country != DiscoverEdition.otherCountry, await files.kept(.charts(country)) == nil else { return own.hasNews }
        return await renew(.charts(DiscoverEdition.otherCountry)).hasNews
    }

    private func take(_ fresh: DiscoverEdition?) async {
        guard let fresh else { return }
        person = await DiscoverListening(library: library, dismissed: memory.dismissed).person(in: fresh.world)
        edition = fresh
        finder = nil
        pickForTheDay()
        changed()
        MidgarLog.info("Discover \(fresh.date): \(fresh.world.catalog.albums.count) albums, \(person.owned.count) of them owned, \(person.artists.count) artists known", category: .content)
    }

    private static func day(at moment: Date) -> Discover.Day {
        Discover.Day(at: moment, secondsFromGMT: TimeZone.current.secondsFromGMT(for: moment))
    }

    private func turnTheDay() {
        let today = Self.day(at: now())
        guard today != day else { return }
        day = today
        pickForTheDay()
        changed()
    }

    /// Keeps the album already picked for the day, or picks one. It waits for the whole catalogue: a feed alone knows too
    /// little to choose from.
    private func pickForTheDay() {
        guard let edition, edition.isWhole else { return }
        let world = edition.world
        if let kept = memory.pick(of: day), let album = world.place(kept.album), !person.dismissed.contains(album) {
            pick = Discover.Pick(album: album, because: kept.because.flatMap(world.artist(id:)), score: 0)
            return
        }
        pick = Discover.Taste.today(world, person, day, past: memory.past(before: day))
        guard let pick else { return }
        memory.remember(DiscoverMemory.Shown(day: day.number, album: world.album(pick.album).id, because: pick.because.map { world.catalog.artists[$0].id }))
    }

    private func watchTheLibrary() {
        guard observers.isEmpty else { return }
        observers = [Library.didUpdateNotification, WantlistService.didChange].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.listenAgain() }
            }
        }
    }

    /// Holds the library against the catalogue again, once whatever changed it has settled.
    private func listenAgain() {
        listening?.cancel()
        listening = Task {
            try? await Task.sleep(for: Self.settling)
            guard !Task.isCancelled, !library.isListingPartial, let edition else { return }
            let heard = await DiscoverListening(library: library, dismissed: memory.dismissed).person(in: edition.world)
            guard !Task.isCancelled, heard != person else { return }
            person = heard
            pickForTheDay()
            changed()
        }
    }

    /// Where an album stands with the person, one the catalogue does not hold included.
    func standing(of album: Discover.Album) -> Discover.Place {
        if let world = edition?.world, let place = world.place(album.id) { return person.place(world, place) }
        let key = WantlistService.normKey(kind: .album, title: album.title, artist: album.credit)
        return WantlistService.shared.wantedItems().contains { $0.normKey == key } ? .wanted : .none
    }

    /// Puts an album on the Wantlist or takes it off again, one the catalogue does not hold included.
    func want(_ album: Discover.Album, _ isWanted: Bool) {
        if let place = edition?.world.place(album.id) { person.want(place, isWanted) }
        if isWanted {
            WantlistService.shared.addManual(kind: .album, title: album.title, artist: album.credit, imageURL: Discover.cover(album.art, pixels: 600)?.absoluteString)
        } else {
            WantlistService.shared.setState(.dismissed, normKey: WantlistService.normKey(kind: .album, title: album.title, artist: album.credit))
        }
        changed()
    }

    /// Says no to an album, or takes that back. What is said no to is not offered again.
    func dismiss(_ album: Int, _ isDismissed: Bool) {
        guard let edition else { return }
        let id = edition.world.album(album).id
        if isDismissed {
            memory.dismiss(id)
        } else {
            memory.bringBack(id)
        }
        person.dismiss(album, isDismissed)
        pickForTheDay()
        changed()
    }

    /// Search over the catalogue in hand, made ready the first time it is asked for.
    func search() async -> Discover.Finder? {
        guard let world = edition?.world else { return nil }
        let task = finder ?? Task.detached(priority: .userInitiated) { Discover.Finder(world) }
        finder = task
        return await task.value
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}
