import Foundation

extension Discover {

    /// Everything an album's page shows beyond its card, as the builder writes it into `albums/<shard>`: the critics
    /// publication by publication, the songs, the people, the charts, the honours, the story and the places that sell the
    /// album. Every field may be missing, and a field this version does not know is passed over.
    public struct AlbumDetails: Sendable, Hashable {
        /// The album's Wikidata item, which leads to its article in any language.
        public var wikidata = ""
        /// The title of its English Wikipedia article.
        public var article = ""
        public var critics: Critics?
        public var tracks: [Song] = []
        public var people: [Credit] = []
        public var charts: [Peak] = []
        public var certifications: [Certification] = []
        public var honours: [Honour] = []
        /// What the album is, in a paragraph or two.
        public var about = ""
        public var story: [StoryPart] = []
        public var labels: [String] = []
        public var producers: [String] = []
        public var studios: [String] = []
        /// When it was recorded, as the article words it: "May 2025 – January 2026".
        public var recorded = ""
        public var seconds = 0
        /// How many editions of it MusicBrainz lists.
        public var editions = 0
        /// The pages that sell or give this very album.
        public var stores: [StorePage] = []

        public init() {}

        /// Who wrote every song of the album, empty when its songs have different writers or one of them names nobody.
        public var songwriters: [String] {
            guard let first = tracks.first?.writers else { return [] }
            return tracks.allSatisfy { $0.writers.count == first.count && $0.writers.allSatisfy(first.contains) } ? first : []
        }
    }

    /// What the critics made of it: a score out of 100 with how many reviews it stands on, and the reviews themselves.
    public struct Critics: Sendable, Hashable {
        public var score = 0
        public var count = 0
        /// Metacritic's own score, when the article gives one.
        public var metacritic: Int?
        public var reviews: [Review] = []
    }

    public struct Review: Sendable, Hashable {
        public var by = ""
        /// Out of 100; missing for a review that gives words and no score.
        public var score: Int?
        /// The verdict as the publication gives it: "4/5", "9.0/10", "A−".
        public var verdict = ""
        public var url = ""
    }

    public struct Song: Sendable, Hashable {
        public var disc = 0
        public var number = 0
        public var title = ""
        public var seconds = 0
        public var writers: [String] = []
        /// Who it is by when that is not the album's artist, or who guests on it.
        public var credit = ""

        public init(disc: Int = 0, number: Int = 0, title: String = "", seconds: Int = 0, writers: [String] = [], credit: String = "") {
            self.disc = disc
            self.number = number
            self.title = title
            self.seconds = seconds
            self.writers = writers
            self.credit = credit
        }
    }

    /// Someone who made the album, and what they did.
    public struct Credit: Sendable, Hashable {
        public var name = ""
        public var did = ""
        public var part = Part.player

        /// Which part of the work a person did.
        public enum Part: String, Sendable, CaseIterable {
            case player
            case guest
            case desk
        }
    }

    /// The highest an album stood in one country, by its ISO 3166 code.
    public struct Peak: Sendable, Hashable {
        public var country = ""
        public var place = 0
    }

    public struct Certification: Sendable, Hashable {
        public var country = ""
        /// "gold", "platinum", "diamond" or "silver".
        public var award = ""
        public var times = 0
    }

    /// A list it is on or a prize it won.
    public struct Honour: Sendable, Hashable {
        public var by = ""
        public var what = ""
        public var year = ""
        /// Its place on the list, 0 for a prize or a list without places.
        public var place = 0
    }

    public struct StoryPart: Sendable, Hashable {
        public var kind: Kind
        public var text: String

        /// What a part of the story is about. The order here is the order of the page.
        public enum Kind: String, Sendable, CaseIterable {
            case background, recording, music, artwork, reception, legacy
        }
    }

    /// A page that sells or gives the album, with its store's key.
    public struct StorePage: Sendable, Hashable {
        public var store = ""
        public var url = ""

        public init(store: String, url: String) {
            self.store = store
            self.url = url
        }
    }

    /// How many files the details are spread over.
    static let shards: UInt32 = 1_024

    /// The shard an album's details are in, as the three hex digits the route takes: FNV-1a of the album's id, so every
    /// client and the builder agree.
    public static func shard(_ id: String) -> String {
        let hash = id.utf8.reduce(UInt32(0x811c_9dc5)) { ($0 ^ UInt32($1)) &* 0x0100_0193 }
        let digits = String(hash % shards, radix: 16)
        return String(repeating: "0", count: 3 - digits.count) + digits
    }

    /// The details of one album out of the answer for its shard, `nil` when the shard has none on it.
    public static func details(of id: String, in shard: Data) -> AlbumDetails? {
        guard let whole = try? JSONSerialization.jsonObject(with: shard) as? [String: Any],
              let albums = whole["albums"] as? [String: Any], let album = albums[id] as? [String: Any] else { return nil }
        return AlbumDetails(Fields(album))
    }
}

/// The fields of one thing in an answer, each read as what it should be or left out.
struct DiscoverFields {
    private let values: [String: Any]

    init(_ values: [String: Any]) {
        self.values = values
    }

    func text(_ key: String) -> String {
        values[key] as? String ?? ""
    }

    func number(_ key: String) -> Int {
        optional(key) ?? 0
    }

    func optional(_ key: String) -> Int? {
        (values[key] as? NSNumber)?.intValue
    }

    func texts(_ key: String) -> [String] {
        (values[key] as? [Any])?.compactMap { $0 as? String } ?? []
    }

    func one<Thing>(_ key: String, _ read: (DiscoverFields) -> Thing?) -> Thing? {
        (values[key] as? [String: Any]).flatMap { read(DiscoverFields($0)) }
    }

    func many<Thing>(_ key: String, _ read: (DiscoverFields) -> Thing?) -> [Thing] {
        (values[key] as? [Any])?.compactMap { ($0 as? [String: Any]).flatMap { read(DiscoverFields($0)) } } ?? []
    }
}

private typealias Fields = DiscoverFields

extension Discover.AlbumDetails {

    fileprivate init(_ fields: Fields) {
        wikidata = fields.text("wikidata")
        article = fields.text("article")
        critics = fields.one("critics", Discover.Critics.init)
        tracks = fields.many("tracks", Discover.Song.init)
        people = fields.many("people", Discover.Credit.init)
        charts = fields.many("charts") { Discover.Peak(country: $0.text("country"), place: $0.number("place")) }
        certifications = fields.many("certifications") { Discover.Certification(country: $0.text("country"), award: $0.text("award"), times: $0.number("times")) }
        honours = fields.many("honours") { Discover.Honour(by: $0.text("by"), what: $0.text("what"), year: $0.text("year"), place: $0.number("place")) }
        about = fields.text("about")
        story = fields.many("story") { part in
            Discover.StoryPart.Kind(rawValue: part.text("kind")).map { Discover.StoryPart(kind: $0, text: part.text("text")) }
        }
        labels = fields.texts("labels")
        producers = fields.texts("producers")
        studios = fields.texts("studios")
        recorded = fields.text("recorded")
        seconds = fields.number("seconds")
        editions = fields.number("editions")
        stores = fields.many("stores") { Discover.StorePage(store: $0.text("store"), url: $0.text("url")) }
    }
}

extension Discover.Critics {

    fileprivate init(_ fields: Fields) {
        score = fields.number("score")
        count = fields.number("count")
        metacritic = fields.optional("metacritic")
        reviews = fields.many("reviews") {
            Discover.Review(by: $0.text("by"), score: $0.optional("score"), verdict: $0.text("verdict"), url: $0.text("url"))
        }
    }
}

extension Discover.Song {

    fileprivate init(_ fields: Fields) {
        self.init(
            disc: fields.number("disc"), number: fields.number("number"), title: fields.text("title"), seconds: fields.number("seconds"),
            writers: fields.texts("writers"), credit: fields.text("credit")
        )
    }
}

extension Discover.Credit {

    fileprivate init(_ fields: Fields) {
        name = fields.text("name")
        did = fields.text("did")
        part = Part(rawValue: fields.text("part")) ?? .player
    }
}
