import FlaccyCore
import Foundation

/// Discover's page as the iPhone, the iPad and the Mac lay it out: what stands on it from the top, for the chip that is on.
final class DiscoverPageModel {

    typealias Block = Discover.FrontPage.Block

    /// A card that says one thing about the page and offers one step.
    struct Prompt {
        let title: String
        let detail: String
        let button: String
        let symbol: String
        /// Albums that wait behind it.
        let covers: [Discover.Album]
    }

    nonisolated enum State: Equatable {
        /// Nothing is here yet and it is on its way.
        case reading
        /// Nothing is here and nothing came.
        case failed(DiscoverClient.Failure)
        case ready
    }

    private let store: DiscoverStore
    private(set) var page = Discover.Page()
    private(set) var family: Discover.Family?
    /// The catalogue `page` was made from; its cards point into this one.
    private(set) var edition: DiscoverEdition?
    private(set) var person = Discover.Person()
    /// The year the critics' list on the page is of.
    private var criticsYear = 0
    /// The day's album with its details, which its card reads from.
    private(set) var today: DiscoverAlbumModel?
    private var making: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    /// Called whenever there is something else to show.
    var onChange: () -> Void = {}
    /// Called when only today's card has something else to say.
    var onTodayChange: () -> Void = {}

    init(store: DiscoverStore = .shared) {
        self.store = store
        observers = [DiscoverStore.didChange, PurchaseManager.stateDidChange].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.make() }
            }
        }
        make()
    }

    isolated deinit {
        making?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    var day: Discover.Day { store.day }
    var country: String { edition?.country ?? DiscoverEdition.otherCountry }

    var state: State {
        if edition != nil { return .ready }
        if let failure = store.failure, !store.isReading { return .failed(failure) }
        return .reading
    }

    /// Whether the personal shelves are the person's to see.
    var isOpen: Bool { PurchaseManager.shared.allowsPlayback }

    /// Narrows every shelf to one family of music, or to all of them again.
    func narrow(to family: Discover.Family?) {
        guard family != self.family else { return }
        self.family = family
        make()
    }

    /// Works the page out off the main thread; one asked for since takes its place.
    private func make() {
        guard let edition = store.edition else {
            onChange()
            return
        }
        making?.cancel()
        let (person, day, family, pick) = (store.person, store.day, family, store.pick)
        making = Task {
            let (page, year) = await Self.page(edition.world, person, day, family: family, today: pick)
            guard !Task.isCancelled else { return }
            (self.page, criticsYear, self.edition, self.person) = (page, year, edition, person)
            readToday()
            onChange()
        }
    }

    /// Reads the details of the day's album once it is picked, and of the next one when the day turns.
    private func readToday() {
        guard let pick = page.today, let album = edition?.world.album(pick.album) else { return today = nil }
        guard today?.album.id != album.id else { return }
        let model = DiscoverAlbumModel(album, store: store)
        model.onChange = { [weak self] in self?.onTodayChange() }
        model.read()
        today = model
    }

    /// What today's card says, `nil` until an album is picked.
    var todaysWords: DiscoverTodayWords? {
        today.map { DiscoverTodayWords($0, because: page.today?.because) }
    }

    @concurrent
    private static func page(_ world: Discover.World, _ person: Discover.Person, _ day: Discover.Day, family: Discover.Family?, today: Discover.Pick?) async -> (Discover.Page, criticsYear: Int) {
        (Discover.Page(world, person, day, family: family, today: today), Discover.Page.criticsYear(world, day))
    }

    func shelf(_ kind: Discover.ShelfKind) -> Discover.Shelf? {
        page.shelves.first { $0.kind == kind }
    }

    /// What stands where on the page, for the room a client has.
    private var front: Discover.FrontPage? {
        edition.map { edition in
            Discover.FrontPage(
                page: page, criticsYear: criticsYear, isWhole: edition.isWhole, isKnown: person.isKnown, isOld: store.failure != nil, isOpen: isOpen
            )
        }
    }

    /// What stands beside today's album in a big window, by its place there.
    func stage(on room: Discover.Front) -> [Discover.Shelf] {
        front?.stage(on: room) ?? []
    }

    /// What stands on the page from the top, line by line.
    func lines(on room: Discover.Front) -> [[Block]] {
        front?.lines(on: room) ?? []
    }

    /// What stands where the personal shelves were once the free days are over.
    var lockedPrompt: Prompt {
        let waiting = page.shelves.filter(\.kind.isPersonal).flatMap(\.cards)
        return Prompt(
            title: String(localized: "\(page.personal) albums picked for you"),
            detail: String(localized: "For You, New from Your Artists, Because You Play and Missing from Your Shelves come with Flaccy Pro. Everything else in Discover stays free."),
            button: String(localized: "See Flaccy Pro"), symbol: "sparkles", covers: edition.map { edition in waiting.prefix(5).map { edition.world.album($0.album) } } ?? []
        )
    }

    /// What stands there while there is too little music to go by.
    var unknownPrompt: Prompt {
        let known = person.artists.count
        return Prompt(
            title: String(localized: "Discover starts with your music"),
            detail: known == 0
                ? String(localized: "Add music, and albums picked from what you play appear here. The picking happens on this device.")
                : String(localized: "Flaccy recognizes \(known) of your artists so far. From \(Discover.Person.fewestArtists) on it picks albums for you, on this device."),
            button: String(localized: "Add Music"), symbol: "plus", covers: []
        )
    }

    /// Why the page is an old one, in a sentence.
    var notice: String? {
        guard let edition, let failure = store.failure else { return nil }
        let date = DiscoverCopy.date(edition.date)
        return switch failure {
        case .unreachable: String(localized: "No connection. This is Discover from \(date).")
        case .server: String(localized: "Discover isn't answering right now. This is from \(date).")
        }
    }

    /// What to say when there is nothing to show.
    static func words(for failure: DiscoverClient.Failure) -> (title: String, detail: String) {
        switch failure {
        case .unreachable:
            (String(localized: "Discover Needs a Connection"), String(localized: "It comes down once and works offline after that. Connect to the internet and try again."))
        case .server(let status):
            (String(localized: "Discover Isn't Answering"), String(localized: "Its server gave an error (\(status)). Try again in a moment."))
        }
    }

    func open(anew: Bool = false) {
        store.open(anew: anew)
    }
}
