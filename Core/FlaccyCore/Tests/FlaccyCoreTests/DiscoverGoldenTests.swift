@testable import FlaccyCore
import Foundation
import XCTest

/// Replays `Fixtures/discover-golden.json`, which the Rust client writes from its own half of Discover
/// (`FLACCY_WRITE_DISCOVER_GOLDEN=1 cargo test -p flaccy-library discover`), so every client reads the same catalogue,
/// knows the same library in it and picks the same albums on the same day.
final class DiscoverGoldenTests: XCTestCase {

    private struct Golden: Decodable {
        struct Album: Decodable { var title: String, artist: String, year: String?, songs: Int }
        struct Plays: Decodable { var credit: String, all: Int, recent: Int }
        struct Names: Decodable { var credit: String, names: [String] }
        struct Meets: Decodable {
            struct Pair: Decodable { var one: String, other: String, same: Bool }
            var titles: [Pair], artists: [Pair]
        }
        struct Page: Decodable {
            var who: String, date: String, number: Int64, family: String?, today: String, past: [String], instead: String, week: [String], families: [String], personal: Int, front: [String],
                shelves: [String]
        }
        struct Shelf: Decodable { var kind: String, number: Int, family: String?, shelf: String }
        struct Search: Decodable { var text: String, artists: [String], albums: [String] }
        struct Filter: Decodable {
            var family: String?, genre: Int?, decade: Int?, score: Int, kind: String?, hidesOwned: Bool, sort: String, count: Int, left: Int, first: [String], families: [String],
                genres: [String], decades: [String], kinds: [String]
        }
        struct Find: Decodable { var title: String, credit: String, year: Int, id: String? }
        struct Board: Decodable { var width: Double, height: Double, front: String, sheet: String, grid: String, banners: [String], lying: String }
        struct Cover: Decodable { var art: String, pixels: Int, url: String?, name: String }
        struct Date: Decodable { var date: String, day: String, ahead: Int? }
        struct Shard: Decodable { var id: String, shard: String }
        struct Apple: Decodable {
            struct Match: Decodable { var songs: [String], places: [Int] }
            var lookup: String, search: String, lookupAddress: String, searchAddress: String, samples: [String], songs: [String], albums: [String], matches: [Match]
        }
        struct Around: Decodable { var id: String, others: [String], heardWith: [String] }
        struct Lacked: Decodable { var artist: String, name: String, named: String?, albums: [String] }
        struct Offers: Decodable { var title: String, credit: String, apple: Int64, country: String, pages: [[String]], offers: [String] }

        var catalog: String, feed: String, albums: [String], library: [Album], plays: [Plays], wanted: [String], held: [String], dismissed: [String], person: [String], names: [Names], meets: Meets, pages: [Page],
            shelves: [Shelf], searches: [Search], filters: [Filter], finds: [Find], boards: [Board], covers: [Cover], dates: [Date], shards: [Shard], offers: [Offers], around: [Around], lacked: [Lacked], apple: Apple, answer: String,
            details: [String: [String]]
    }

    private static let golden: Golden = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/discover-golden.json")
        do {
            return try JSONDecoder().decode(Golden.self, from: Data(contentsOf: url))
        } catch {
            fatalError("discover-golden.json could not be read: \(error)")
        }
    }()

    private static let world: Discover.World = {
        guard var catalog = Discover.Catalog(text: Data(golden.catalog.utf8)), let feed = Discover.Catalog(text: Data(golden.feed.utf8)) else {
            fatalError("the catalogue reads")
        }
        catalog.merge(feed)
        return Discover.World(catalog)
    }()

    private static let person: Discover.Person = {
        let library = DiscoverLibrary.known(
            albums: golden.library.map { DiscoverLibrary.Shelved(title: $0.title, artist: $0.artist, year: $0.year, songs: $0.songs) },
            plays: golden.plays.map { DiscoverLibrary.Plays(credit: $0.credit, all: $0.all, recent: $0.recent) },
            wanted: Set(golden.wanted), held: Set(golden.held), dismissed: Set(golden.dismissed)
        )
        return Discover.Person(world, library)
    }()

    private var golden: Golden { Self.golden }
    private var world: Discover.World { Self.world }

    func testTheCatalogueReadsAndTheFeedLiesOverIt() {
        let read = stride(from: 0, to: world.catalog.albums.count, by: 3).map { describe(world.album($0)) }
        XCTAssertEqual(read, golden.albums)
    }

    func testCreditsAreLookedForTheSameWay() {
        for item in golden.names { XCTAssertEqual(DiscoverLibrary.names(item.credit), item.names, item.credit) }
    }

    func testNamesThatMeanTheSameMeet() {
        for (pairs, key) in [(golden.meets.titles, Discover.Names.base), (golden.meets.artists, Discover.Names.artist)] {
            for pair in pairs { XCTAssertEqual(key(pair.one) == key(pair.other), pair.same, "\(pair.one) \(key(pair.one)) | \(pair.other) \(key(pair.other))") }
        }
    }

    func testTheLibraryIsKnownTheSame() {
        let person = Self.person
        var lines = person.artists.sorted { $0.key < $1.key }.map { place, known in
            "\(world.catalog.artists[place].id) \(String(format: "%.6f", known.weight)) \(known.recent) \(known.plays) \(known.songs)"
        }
        lines.append(person.families.map(\.rawValue).joined(separator: " "))
        lines += world.catalog.albums.indices.compactMap { album in
            switch person.place(world, album) {
            case .owned: "\(id(album)) owned"
            case .held: "\(id(album)) held"
            case .part(let songs): "\(id(album)) part \(songs)"
            case .wanted: "\(id(album)) wanted"
            case .none: person.dismissed.contains(album) ? "\(id(album)) dismissed" : nil
            }
        }
        XCTAssertEqual(lines, golden.person)
    }

    func testThePageIsTheSame() {
        for item in golden.pages {
            let label = "\(item.who) \(item.date) \(item.family ?? "")"
            let person = item.who == "known" ? Self.person : Discover.Person()
            let day = Discover.Day(date: item.date, number: item.number)
            let today = Discover.Taste.today(world, person, day, past: [])
            XCTAssertEqual(describe(today), item.today, label)
            XCTAssertEqual(describe(Discover.Taste.today(world, person, day, past: Set(item.past))), item.instead, label)
            let week = today.map { Discover.Leaf.week(world, person, from: day, pick: $0, past: []) } ?? []
            XCTAssertEqual(week.map(describe), item.week, label)
            let page = Discover.Page(world, person, day, family: item.family.flatMap(Discover.Family.init), today: today)
            XCTAssertEqual(page.families.map(\.rawValue), item.families, label)
            XCTAssertEqual(page.personal, item.personal, label)
            XCTAssertEqual(page.shelves.map(describe), item.shelves, label)
            let front = Discover.FrontPage(page: page, criticsYear: Discover.Page.criticsYear(world, day), isWhole: true, isKnown: person.isKnown, isOld: false, isOpen: true)
            XCTAssertEqual(describe(front), item.front, label)
        }
    }

    func testEveryShelfIsTheSameInFull() {
        let day = Discover.Day(date: "2026-12-23", number: 20_810)
        for item in golden.shelves {
            let shelf = Discover.Page.shelf(world, Self.person, day, kind(item.kind, item.number), family: item.family.flatMap(Discover.Family.init), most: Discover.Page.inAll, shown: [])
            XCTAssertEqual(describe(shelf), item.shelf, "\(item.kind) \(item.family ?? "")")
        }
    }

    func testSearchAnswersTheSame() {
        let finder = Discover.Finder(world)
        for item in golden.searches {
            let found = finder.found(world, item.text, artists: 4, albums: 12)
            XCTAssertEqual(found.artists.map { world.catalog.artists[$0].id }, item.artists, item.text)
            XCTAssertEqual(found.albums.map(id), item.albums, item.text)
        }
    }

    func testFiltersLeaveTheSame() {
        let all = Array(world.catalog.albums.indices)
        for item in golden.filters {
            let filter = Discover.Filter(
                family: item.family.flatMap(Discover.Family.init), genre: item.genre, decade: item.decade, score: item.score, kind: item.kind.flatMap(Discover.Kind.init), hidesOwned: item.hidesOwned
            )
            let left = filter.applied(world, Self.person, to: all, sort: Discover.Sort(rawValue: item.sort) ?? .listed)
            XCTAssertEqual(filter.count, item.count)
            XCTAssertEqual(left.count, item.left, item.sort)
            XCTAssertEqual(left.prefix(20).map(id), item.first, item.sort)
            XCTAssertEqual(filter.families(world, Self.person, all).map { "\($0.value.rawValue) \($0.count)" }, item.families)
            XCTAssertEqual(filter.genres(world, Self.person, all).map { "\($0.value) \($0.count)" }, item.genres)
            XCTAssertEqual(filter.decades(world, Self.person, all).map { "\($0.value) \($0.count)" }, item.decades)
            XCTAssertEqual(filter.kinds(world, Self.person, all).map { "\($0.value.rawValue) \($0.count)" }, item.kinds)
        }
    }

    func testAFamilyCountsTheAlbumsAWallNarrowedToItHolds() {
        let all = Array(world.catalog.albums.indices)
        XCTAssertEqual(world.count(in: nil), all.count)
        let families = Discover.Filter().families(world, Self.person, all)
        XCTAssertGreaterThan(families.count, 1)
        for (family, count) in families {
            XCTAssertEqual(world.count(in: family), count, family.rawValue)
        }
    }

    func testAnAlbumIsFoundByItsNameTheSame() {
        for item in golden.finds { XCTAssertEqual(DiscoverLibrary.find(world, title: item.title, credit: item.credit, year: item.year).map(id), item.id, item.title) }
    }

    func testWhatStandsAroundAnAlbumIsTheSame() throws {
        let day = Discover.Day(date: "2026-12-23", number: 20_810)
        for item in golden.around {
            let album = try XCTUnwrap(world.place(item.id))
            XCTAssertEqual(Discover.Taste.others(world, album).map(id), item.others, item.id)
            XCTAssertEqual(Discover.Taste.heardWith(world, world.album(album).artists, day, most: 12).map(id), item.heardWith, item.id)
        }
    }

    func testWhatAnArtistsPageOffersIsTheSame() throws {
        for item in golden.lacked {
            let artist = try XCTUnwrap(DiscoverLibrary.artist(world, named: "Nobody at All", id: item.artist))
            XCTAssertEqual(world.catalog.artists[artist].id, item.artist)
            XCTAssertEqual(DiscoverLibrary.artist(world, named: item.name.uppercased(), id: nil).map { world.catalog.artists[$0].id }, item.named, item.name)
            XCTAssertEqual(Discover.Taste.lacking(world, Self.person, of: artist).map(id), item.albums, item.artist)
        }
        XCTAssertTrue(golden.lacked.contains { $0.albums.count > 2 })
    }

    func testBoardsStandTheSame() {
        for item in golden.boards {
            let label = "\(item.width) by \(item.height)"
            let front = Discover.Front(width: item.width, height: item.height)
            let sizes = [front.margin, front.gap, front.today].map(fixed).joined(separator: " ")
            let covers = [front.cover, front.stageHeight, front.shelf(between: 18).cover, front.shelf(between: 18).gap].map(fixed).joined(separator: " ")
            XCTAssertEqual("\(sizes) \(front.lies) \(front.lists) \(fixed(front.list)) \(front.places) \(front.lanes) \(covers) \(front.lines)", item.front, label)
            let sheet = Discover.Sheet(width: item.width, height: item.height)
            let columns = sheet.columns.map { "\(fixed($0.width)) \($0.sections.map(\.rawValue).joined(separator: "+"))" }.joined(separator: ", ")
            XCTAssertEqual("\(fixed(sheet.margin)) \(fixed(sheet.gap)) \(columns)", item.sheet, label)
            let (grid, plain, within) = (Discover.Grid(width: item.width), Discover.Grid(width: item.width, hasFilters: false), Discover.Grid(within: item.width))
            XCTAssertEqual(
                "\(fixed(grid.margin)) \(fixed(grid.gap)) \(fixed(grid.filters)) \(grid.columns) \(fixed(grid.cover)), \(plain.columns) \(fixed(plain.cover)), \(within.columns) \(fixed(within.cover))",
                item.grid, label
            )
            let banners = [(true, true), (true, false), (false, true)].map { Discover.Banner(width: item.width, hasStory: $0.0, hasScore: $0.1) }
            XCTAssertEqual(banners.map(describe), item.banners, label)
            let lying = Discover.Lying(start: 304, end: item.width - 22, hasMore: true)
            XCTAssertEqual(describe([lying.words, lying.aside]), item.lying, label)
        }
    }

    private func describe(_ parts: [Discover.Banner.Span?]) -> String {
        parts.map { $0.map { "\(fixed($0.start))+\(fixed($0.width))" } ?? "-" }.joined(separator: " ")
    }

    private func describe(_ banner: Discover.Banner) -> String {
        let sizes = [banner.pad, banner.height, banner.cover, banner.buttons].map(fixed).joined(separator: " ")
        return "\(sizes) \(describe([banner.words, banner.story, banner.score]))"
    }

    func testAddressesDatesAndShardsAreTheSame() {
        for item in golden.covers {
            XCTAssertEqual(Discover.cover(item.art, pixels: item.pixels)?.absoluteString, item.url, "\(item.art) \(item.pixels)")
            XCTAssertEqual(Discover.coverName(item.art), item.name, item.art)
        }
        for item in golden.dates { XCTAssertEqual(Discover.Dates.ahead(item.date, of: item.day), item.ahead, item.date) }
        for item in golden.shards { XCTAssertEqual(Discover.shard(item.id), item.shard, item.id) }
    }

    func testStoresAreOfferedTheSame() {
        for item in golden.offers {
            let pages = item.pages.map { Discover.StorePage(store: $0[0], url: $0[1]) }
            let offers = Discover.offers(title: item.title, credit: item.credit, apple: item.apple, country: item.country, pages: pages)
            XCTAssertEqual(offers.map { "\($0.store.name) \($0.store.gives) \($0.isExact) \($0.url.absoluteString)" }, item.offers, item.title)
        }
    }

    func testDetailsReadTheSame() {
        for (id, lines) in golden.details {
            let details = Discover.details(of: id, in: Data(golden.answer.utf8))
            XCTAssertEqual(details.map(describe), lines, id)
        }
        XCTAssertNil(Discover.details(of: "Q404", in: Data(golden.answer.utf8)))
        XCTAssertNil(Discover.details(of: "Q1", in: Data("not an answer".utf8)))
    }

    func testApplesAnswersReadTheSame() {
        let apple = golden.apple
        XCTAssertEqual(Discover.AppleStore.samplesURL(1_109_714_933, country: "fi")?.absoluteString, apple.lookupAddress)
        XCTAssertEqual(Discover.AppleStore.searchURL("sigur r\u{f3}s ( )", country: "is")?.absoluteString, apple.searchAddress)
        let samples = Discover.AppleStore.samples(in: Data(apple.lookup.utf8))
        XCTAssertEqual(samples.map { "\($0.disc)-\($0.number) | \($0.title) | \($0.credit) | \($0.seconds) | \($0.url)" }, apple.samples)
        XCTAssertEqual(Discover.AppleStore.songs(of: samples).map { "\($0.disc)-\($0.number) | \($0.title) | \($0.seconds)" }, apple.songs)
        let albums = Discover.AppleStore.albums(in: Data(apple.search.utf8))
        XCTAssertEqual(albums.map { "\($0.id) | \($0.title) | \($0.credit) | \($0.date) | \($0.kind.rawValue) | \($0.songs) | \($0.apple) | \($0.art)" }, apple.albums)
        for match in apple.matches {
            let places = Discover.AppleStore.matched(samples, to: match.songs.map { Discover.Song(title: $0) })
            XCTAssertEqual(places.map { $0 ?? -1 }, match.places)
        }
        XCTAssertEqual(Discover.AppleStore.samples(in: Data("<html>".utf8)), [])
    }

    func testWhatIsNoCatalogueIsRefused() {
        XCTAssertNil(Discover.Catalog(text: Data()))
        XCTAssertNil(Discover.Catalog(text: Data("flaccy-discover\t2\t2026-12-23\n".utf8)))
        XCTAssertNil(Discover.Catalog(text: Data("<!DOCTYPE html>".utf8)))
        XCTAssertNotNil(Discover.Catalog(text: Data("flaccy-discover\t1\t2026-12-23\n".utf8)))
    }
}

/// How each thing is written in the fixture.
extension DiscoverGoldenTests {

    private func id(_ album: Int) -> String { world.album(album).id }

    private func fixed(_ value: Double) -> String { String(format: "%.2f", value) }

    private func kind(_ key: String, _ number: Int) -> Discover.ShelfKind {
        let plain: [Discover.ShelfKind] = [.forYou, .fromYours, .trending, .notable, .soon, .missing, .bestSellers, .mostPlayed, .prizes, .onThisDay, .gems, .decades]
        switch key {
        case "because": return .because(number)
        case "critics": return .critics(number)
        default: return plain.first { $0.key == key } ?? .forYou
        }
    }

    private func describe(_ album: Discover.Album) -> String {
        let catalog = world.catalog
        let parts: [String] = [
            album.id, album.title, album.also.joined(separator: " / "), album.credit, album.artists.map { catalog.artists[$0].id }.joined(separator: " "), album.date, album.kind.rawValue,
            album.genres.map { catalog.genres[$0].name }.joined(separator: ", "), "\(album.score)/\(album.reviews) \(String(format: "%.3f", album.standing))", "\(album.popularity)",
            "\(album.songs)", "\(album.apple)", album.art, String(format: "%06x", album.colour),
        ]
        return parts.joined(separator: " | ")
    }

    private func describe(_ pick: Discover.Pick?) -> String {
        guard let pick else { return "none" }
        return "\(id(pick.album)) < \(pick.because.map { world.catalog.artists[$0].id } ?? "nobody") \(String(format: "%.6f", pick.score))"
    }

    private func describe(_ leaf: Discover.Leaf) -> String {
        let because = leaf.because.isEmpty ? "nobody" : "\(leaf.becauseID) \(leaf.because)"
        let album = [leaf.title, leaf.credit, leaf.facts.joinedByDots(), "\(leaf.score)/\(leaf.reviews)", "\(leaf.apple)", leaf.art, String(format: "%06x", leaf.colour)].joined(separator: " | ")
        return "\(leaf.day) \(leaf.id) | \(album) < \(because)"
    }

    private func describe(_ card: Discover.Card) -> String {
        var said = id(card.album)
        if card.rank > 0 { said += " #\(card.rank)" }
        switch card.moved {
        case .unsaid: break
        case .new: said += " new"
        case .same: said += " same"
        case .up(let places): said += " up \(places)"
        case .down(let places): said += " down \(places)"
        }
        if let artist = card.because { said += " < \(world.catalog.artists[artist].id)" }
        if let shelf = card.shelf { said += " \(shelf.have) of \(shelf.of)" }
        if let years = card.years { said += " \(years) years" }
        return said
    }

    private func describe(_ door: Discover.Door) -> String {
        let leads = switch door.leads {
        case .prize(let place): world.catalog.prizes[place].key
        case .decade(let decade): "\(decade)"
        }
        return "\(leads): \(door.owned) of \(door.albums), \(door.covers.map(id).joined(separator: " "))"
    }

    private func describe(_ kind: Discover.ShelfKind) -> String {
        switch kind {
        case .because(let artist): "because \(world.catalog.artists[artist].id)"
        case .critics(let year): "critics \(year)"
        default: kind.key
        }
    }

    private func describe(_ front: Discover.FrontPage) -> [String] {
        [(393, 650), (1_194, 634), (1_440, 900), (1_920, 1_000), (2_560, 1_400), (3_560, 1_900)].map { width, height in
            let room = Discover.Front(width: Double(width), height: Double(height))
            let lines = front.lines(on: room).map { line in
                line.map { block in if case .shelf(let kind) = block { describe(kind) } else { "\(block)".uppercased() } }.joined(separator: " + ")
            }
            return "\(width): \(front.stage(on: room).map { describe($0.kind) }.joined(separator: ", ")) | \(lines.joined(separator: " / "))"
        }
    }

    private func describe(_ shelf: Discover.Shelf) -> String {
        "\(describe(shelf.kind)) = \((shelf.cards.map(describe) + shelf.doors.map(describe)).joined(separator: "; "))"
    }

    private func describe(_ details: Discover.AlbumDetails) -> [String] {
        var lines = [
            "\(details.wikidata) | \(details.article) | \(details.about) | \(details.recorded) | \(details.seconds) | \(details.editions)",
            [details.labels, details.producers, details.studios, details.songwriters].map { $0.joined(separator: ", ") }.joined(separator: " | "),
        ]
        if let critics = details.critics {
            lines.append("\(critics.score) of \(critics.count), \(critics.metacritic.map(String.init) ?? "none")")
            lines += critics.reviews.map { "\($0.by) | \($0.score.map(String.init) ?? "none") | \($0.verdict) | \($0.url)" }
        }
        lines += details.tracks.map { "\($0.disc)-\($0.number) | \($0.title) | \($0.seconds) | \($0.writers.joined(separator: ", ")) | \($0.credit)" }
        lines += details.people.map { "\($0.name) | \($0.did) | \($0.part.rawValue)" }
        lines += details.charts.map { "\($0.country) \($0.place)" }
        lines += details.certifications.map { "\($0.country) \($0.award) \($0.times)" }
        lines += details.honours.map { "\($0.by) | \($0.what) | \($0.year) | \($0.place)" }
        lines += details.story.map { "\($0.kind.rawValue) | \($0.text)" }
        lines += details.stores.map { "\($0.store) \($0.url)" }
        return lines
    }
}
