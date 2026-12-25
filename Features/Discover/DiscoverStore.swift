import FlaccyCore
import Foundation
import MidgarCore

/// Discover on this device: the catalogue as it stands today, what the person's own music says of it, and the album picked
/// for the day. Every screen of Discover reads it, and Home the one album it shows. It reads the network while a screen of
/// Discover is open, and otherwise only when Home runs out of albums for the days to come.
final class DiscoverStore {

    static let shared = DiscoverStore(now: clock)

    static let didChange = Notification.Name("DiscoverDidChange")
    /// Posted when another album is the day's, for Home.
    static let leafDidChange = Notification.Name("DiscoverLeafDidChange")

    /// How long an answer stands before the server is asked again.
    private static let standsFor: TimeInterval = 3 * 60 * 60
    /// How long the library is left to settle before it is held against the catalogue again.
    private static let settling: Duration = .milliseconds(800)
    /// How long Home waits before it has the network asked for its albums again.
    private static let homeAsksEvery: TimeInterval = 60 * 60

    private(set) var edition: DiscoverEdition?
    private(set) var person = Discover.Person()
    private(set) var day: Discover.Day
    /// The album of the day; none until the whole catalogue is in.
    private(set) var pick: Discover.Pick?
    /// Why the last question to the server came to nothing, `nil` once one is answered.
    private(set) var failure: DiscoverClient.Failure?

    private let files: DiscoverFiles
    private let covers: DiscoverCovers
    private let memory: DiscoverMemory
    private let library: LibraryProviding
    private let country: String
    private let now: () -> Date
    private let looksAfterLoansEvery: Duration
    private var askedAt: Date?
    private var stockedAt: Date?
    /// How many pixels wide Home shows a cover, once it has said so.
    private var homePixels: Int?
    /// Whether a screen of Discover has been open, which then keeps the catalogue in hand.
    private var isWanted = false
    /// The pages outside of Discover that have the catalogue on loan.
    private let borrowers = NSHashTable<AnyObject>.weakObjects()
    /// The day's album when it was said no to or marked as owned, for it to come back if that is taken back.
    private var refused: Discover.Leaf?
    /// The library's albums by title and credit, for an album the catalogue in hand does not hold.
    private var shelf: [String: Album]?
    private var stocking: Task<Void, Never>?
    private var reading: Task<Void, Never>?
    private var listening: Task<Void, Never>?
    private var looking: Task<Void, Never>?
    private var bringing: Task<Void, Never>?
    /// The covers `bringing` is after, by the size they are wanted in.
    private var brought: [String] = []
    private var turning: Task<Void, Never>?
    private var resting: Task<Void, Never>?
    private var finder: Task<Discover.Finder, Never>?
    private var observers: [NSObjectProtocol] = []

    /// A catalogue on loan is looked after every so often, which is how long it stays in hand for the next page like the last.
    init(
        files: DiscoverFiles = .shared, covers: DiscoverCovers = .shared, memory: DiscoverMemory = DiscoverMemory(),
        library: LibraryProviding = Library.shared, country: String? = nil, now: @escaping () -> Date = { Date() },
        looksAfterLoansEvery: Duration = .seconds(3 * 60)
    ) {
        self.files = files
        self.covers = covers
        self.memory = memory
        self.library = library
        self.country = country ?? Locale.current.region?.identifier.lowercased() ?? DiscoverEdition.otherCountry
        self.now = now
        self.looksAfterLoansEvery = looksAfterLoansEvery
        day = Self.day(at: now())
    }

    /// The device's clock, or in a debug launch with `FLACCY_DISCOVER_DAY=2026-12-24` noon of that day, for a picture of the
    /// invented world to be taken again on another.
    private static var clock: () -> Date {
        #if DEBUG
        let named = ProcessInfo.processInfo.environment["FLACCY_DISCOVER_DAY"].flatMap { try? Date("\($0)T12:00:00Z", strategy: .iso8601) }
        if let named { return { named } }
        #endif
        return { Date() }
    }

    /// Whether anything is still on its way: the page keeps its placeholders while it is.
    var isReading: Bool { reading != nil }

    /// The album of the day as Home shows it, which asks no catalogue.
    var leaf: Discover.Leaf? { memory.leaf(of: Self.day(at: now()).number) }

    /// The albums picked for the days from the last one on which any were, for the watch to show each on its own.
    var week: [Discover.Leaf] { memory.week }

    /// Brings Discover up to date: what is kept at once, then whatever is newer. Called when a screen of it comes on, and
    /// with `anew` when the person asks.
    func open(anew: Bool = false) {
        isWanted = true
        read(anew: anew)
    }

    /// Has the albums of the days to come picked for Home before it runs out of them: once there is none for tomorrow, and at
    /// most once in a while. Over a connection that costs by the byte they are picked from what is kept. What is read for it
    /// is let go of again when no screen of Discover wants it. Their covers are brought in as wide as Home shows them.
    func stockHome(coversOf pixels: Int) {
        homePixels = pixels
        watchTheDay()
        bringCovers()
        let isEarly = stockedAt.map { now().timeIntervalSince($0) < Self.homeAsksEvery } ?? false
        guard !isEarly, memory.leaf(of: Self.day(at: now()).number + 1) == nil else { return }
        stockedAt = now()
        stocking = Task { read(asks: await SampleDownloadPolicy.currentConfirmation() == nil) }
    }

    /// The catalogue for a page outside of Discover that shows albums of it, read from what is kept and without asking the
    /// network. It stays in hand for as long as `borrower` is around, and some minutes more for the next.
    func lend(to borrower: AnyObject) async -> DiscoverEdition? {
        borrowers.add(borrower)
        if edition?.isWhole != true {
            read(asks: false)
            await reading?.value
        }
        lookAfterLoans()
        return edition
    }

    private func lookAfterLoans() {
        guard resting == nil else { return }
        resting = Task { [weak self, looksAfterLoansEvery] in
            repeat { try? await Task.sleep(for: looksAfterLoansEvery) } while self?.borrowers.anyObject != nil
            self?.resting = nil
            self?.rest()
        }
    }

    /// Waits for what `open` or `stockHome` began.
    func settle() async {
        await stocking?.value
        await reading?.value
        await listening?.value
        await looking?.value
        await bringing?.value
    }

    private func read(anew: Bool = false, asks: Bool = true) {
        watchTheLibrary()
        watchTheDay()
        turnTheDay()
        guard reading == nil else { return }
        let isDue = askedAt.map { now().timeIntervalSince($0) >= Self.standsFor } ?? true
        guard anew || isDue || edition?.isWhole != true else { return }
        reading = Task {
            if edition == nil { await take(DiscoverEdition.kept(in: files, country: country)) }
            if asks { await askForNews() }
            reading = nil
            await looking?.value
            rest()
            changed()
        }
    }

    /// Lets go of a catalogue that no screen of Discover wants and that nobody has on loan.
    private func rest() {
        guard !isWanted, reading == nil, borrowers.anyObject == nil else { return }
        (edition, finder, pick, person) = (nil, nil, nil, Discover.Person())
    }

    private func askForNews() async {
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
        memory.dismissed.compactMap(fresh.world.place).forEach { person.dismiss($0, true) }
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
        NotificationCenter.default.post(name: Self.leafDidChange, object: self)
    }

    /// Turns the day while Flaccy stands open, so a page left on overnight shows the morning's album.
    private func watchTheDay() {
        guard turning == nil else { return }
        turning = Task { [weak self] in
            while let left = self?.untilTheDayTurns {
                try? await Task.sleep(for: .seconds(left))
                self?.turnTheDay()
            }
        }
    }

    private var untilTheDayTurns: TimeInterval {
        let now = now()
        return max(DayStableOrder.nextDay(after: now, secondsFromGMT: TimeZone.current.secondsFromGMT(for: now)).timeIntervalSince(now), 1)
    }

    /// Keeps the album already picked for the day, or picks one. It waits for the whole catalogue: a feed alone knows too
    /// little to choose from.
    private func pickForTheDay() {
        guard let edition, edition.isWhole else { return }
        let world = edition.world
        let past = memory.past(before: day.number)
        if let kept = memory.leaf(of: day.number), let album = world.place(kept.id), !person.dismissed.contains(album), !person.held.contains(album) {
            pick = Discover.Pick(album: album, because: kept.becauseID.isEmpty ? nil : world.artist(id: kept.becauseID), score: 0)
        } else {
            pick = Discover.Taste.today(world, person, day, past: past)
        }
        if let pick { lookAhead(from: pick, in: world, past: past) }
    }

    /// Picks the albums of the days to come behind the one of today, away from the main thread, for Home to show each on its
    /// own morning.
    private func lookAhead(from pick: Discover.Pick, in world: Discover.World, past: Set<String>) {
        looking?.cancel()
        looking = Task { [person, day] in
            let week = await Self.week(world, person, from: day, pick: pick, past: past)
            if !Task.isCancelled { lay(week) }
        }
    }

    @concurrent
    private static func week(_ world: Discover.World, _ person: Discover.Person, from day: Discover.Day, pick: Discover.Pick, past: Set<String>) async -> [Discover.Leaf] {
        Discover.Leaf.week(world, person, from: day, pick: pick, past: past)
    }

    /// Brings in the covers of the days to come, for Home's card to be whole on a morning without a network. A connection that
    /// costs by the byte is left alone.
    private func bringCovers() {
        guard let homePixels else { return }
        let arts = memory.week.map(\.art)
        let wanted = arts.map { "\($0)@\(homePixels)" }
        guard wanted != brought else { return }
        bringing?.cancel()
        brought = wanted
        bringing = Task { [covers] in
            let missing = await covers.missing(arts, pixels: homePixels)
            if !missing.isEmpty, await SampleDownloadPolicy.currentConfirmation() == nil {
                for art in missing where !Task.isCancelled { _ = await covers.cover(art, pixels: homePixels) }
            }
            if !Task.isCancelled { brought = [] }
        }
    }

    private func lay(_ week: [Discover.Leaf]) {
        let was = leaf
        memory.lay(week)
        bringCovers()
        if leaf != was { NotificationCenter.default.post(name: Self.leafDidChange, object: self) }
    }

    private func watchTheLibrary() {
        guard observers.isEmpty else { return }
        observers = [Library.didUpdateNotification, WantlistService.didChange].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.shelf = nil
                    self?.listenAgain()
                }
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

    /// Where an album stands with the person, one the catalogue in hand does not hold included, which is then known by its
    /// name.
    func standing(of album: Discover.Album) -> Discover.Place {
        standings(of: [album])[0]
    }

    /// The same for several of them.
    func standings(of albums: [Discover.Album]) -> [Discover.Place] {
        lazy var held = Set(WantlistService.shared.heldAlbums().map(\.normKey))
        lazy var wanted = Set(WantlistService.shared.wantedItems().map(\.normKey))
        return albums.map { album in
            if let world = edition?.world, let place = world.place(album.id) { return person.place(world, place) }
            if named(album) != nil { return .owned }
            let key = WantlistService.normKey(kind: .album, title: album.title, artist: album.credit)
            return held.contains(key) ? .held : wanted.contains(key) ? .wanted : .none
        }
    }

    /// The library's own copy of an album, the fullest when it has several.
    func shelved(_ album: Discover.Album) -> Album? {
        guard let world = edition?.world, let place = world.place(album.id) else { return named(album) }
        return person.owned[place] == nil ? nil : DiscoverListening.shelved(place, in: world, library: library)
    }

    /// Whether the library has an album in a copy the Wantlist would have completed, or replaced by a lossless one.
    func isToBeBettered(_ album: Discover.Album) -> Bool {
        guard let own = shelved(album) else { return false }
        let key = WantlistService.normKey(kind: .album, title: own.title, artist: own.artist)
        return WantlistService.shared.wantedItems().contains { $0.normKey == key }
    }

    /// The album of the catalogue in hand that a title and a credit name, as a line of the Wantlist has them.
    func album(titled title: String, by credit: String) -> Discover.Album? {
        guard let world = edition?.world else { return nil }
        return DiscoverLibrary.find(world, title: title, credit: credit).map(world.album)
    }

    /// Where the catalogue in hand has the artist who goes by a name.
    func artist(named name: String) -> Int? {
        edition.flatMap { DiscoverLibrary.artist($0.world, named: name, id: nil) }
    }

    /// The library's album of the same title and credit.
    private func named(_ album: Discover.Album) -> Album? {
        watchTheLibrary()
        let shelf = shelf ?? Dictionary(library.albums.map { (HomeKeys.album(title: $0.title, credit: $0.artist), $0) }, uniquingKeysWith: { first, _ in first })
        self.shelf = shelf
        return shelf[HomeKeys.album(title: album.title, credit: album.credit)]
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

    /// Marks an album as one the person owns outside of the library, or takes that back, one the catalogue does not hold
    /// included. It is not offered again while it is marked, and another takes its place when it was the day's. Answers what
    /// undoes it.
    func own(_ album: Discover.Album, _ isHeld: Bool) -> () -> Void {
        guard isHeld else {
            disown(album, before: nil)
            return { [self] in _ = own(album, true) }
        }
        let before = WantlistService.shared.own(title: album.title, artist: album.credit, imageURL: Discover.cover(album.art, pixels: 600)?.absoluteString)
        edition?.world.place(album.id).map { person.hold($0, true) }
        offerAgain(album.id, false)
        return { [self] in disown(album, before: before) }
    }

    /// Takes back that an album is owned, and has it stand on the Wantlist again when it did `before`.
    private func disown(_ album: Discover.Album, before: WantlistRecord?) {
        WantlistService.shared.disown(title: album.title, artist: album.credit, before: before)
        if let place = edition?.world.place(album.id) {
            person.hold(place, false)
            let wasWanted = before.map { $0.state == WantlistState.wanted.rawValue && $0.source == WantlistSource.manual.rawValue } ?? false
            if wasWanted { person.want(place, true) }
        }
        offerAgain(album.id, true)
    }

    /// Says no to an album by its id, or takes that back. What is said no to is not offered again, and another album takes the
    /// place of one that was the day's.
    func dismiss(_ album: String, _ isDismissed: Bool) {
        memory.dismiss(album, isDismissed)
        edition?.world.place(album).map { person.dismiss($0, isDismissed) }
        offerAgain(album, !isDismissed)
    }

    /// Goes on after an album may no longer be the day's, or may be again: one that was it comes back.
    private func offerAgain(_ album: String, _ mayBe: Bool) {
        if !mayBe {
            refused = leaf.flatMap { $0.id == album ? $0 : nil } ?? refused
        } else if let refused, refused.id == album {
            self.refused = nil
            if refused.day == Self.day(at: now()).number { lay([refused]) }
        }
        guard edition != nil else { return read(asks: false) }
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

/// Discover's catalogue on loan to a page that is not one of its own, for as long as the page keeps this.
final class DiscoverLoan {

    init() {
        Task { _ = await DiscoverStore.shared.lend(to: self) }
    }
}
