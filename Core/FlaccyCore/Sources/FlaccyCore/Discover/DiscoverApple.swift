import Foundation

extension Discover {

    /// A song as Apple's stores list it, with half a minute of it to hear.
    public struct Sample: Sendable, Hashable {
        public var disc: Int
        public var number: Int
        public var title: String
        public var credit: String
        public var seconds: Int
        /// Where the half minute is; empty for a song that has none.
        public var url: String

        public init(disc: Int = 0, number: Int = 0, title: String = "", credit: String = "", seconds: Int = 0, url: String = "") {
            self.disc = disc
            self.number = number
            self.title = title
            self.credit = credit
            self.seconds = seconds
            self.url = url
        }
    }

    /// What Apple's public store lookups give Discover: half a minute of every song of an album, and albums the catalogue
    /// does not hold. A question names the album or the words that were typed and nothing of the person.
    public enum AppleStore {

        /// Where the songs of the album `apple` are asked for in a country's store.
        public static func samplesURL(_ apple: Int64, country: String) -> URL? {
            URL(string: "https://itunes.apple.com/lookup?id=\(apple)&entity=song&limit=200&country=\(country)")
        }

        /// Where albums are searched for by `words`.
        public static func searchURL(_ words: String, country: String) -> URL? {
            URL(string: "https://itunes.apple.com/search?term=\(Discover.encoded(words))&entity=album&limit=25&country=\(country)")
        }

        private static func results(_ answer: Data) -> [DiscoverFields] {
            guard let whole = try? JSONSerialization.jsonObject(with: answer) as? [String: Any] else { return [] }
            return DiscoverFields(whole).many("results", \.self)
        }

        /// The songs in the answer to `samplesURL`, in the album's order.
        public static func samples(in answer: Data) -> [Sample] {
            let songs = results(answer).filter { $0.text("wrapperType") == "track" && $0.text("kind") == "song" }
            return songs.map { entry in
                Sample(
                    disc: entry.number("discNumber"), number: entry.number("trackNumber"), title: entry.text("trackName"), credit: entry.text("artistName"),
                    seconds: (entry.number("trackTimeMillis") + 500) / 1_000, url: entry.text("previewUrl")
                )
            }.enumerated().sorted { ($0.element.disc, $0.element.number, $0.offset) < ($1.element.disc, $1.element.number, $1.offset) }.map(\.element)
        }

        /// The albums in the answer to `searchURL`, in Apple's order. Singles are left out: Discover is about albums.
        public static func albums(in answer: Data) -> [Album] {
            results(answer).filter { $0.text("wrapperType") == "collection" }.compactMap(album)
        }

        private static func album(_ entry: DiscoverFields) -> Album? {
            let named = entry.text("collectionName")
            guard !named.lowercased().hasSuffix(" - single"), let id = entry.optional("collectionId") else { return nil }
            return Album(
                id: "a\(id)", title: title(named), credit: entry.text("artistName"), date: String(entry.text("releaseDate").prefix(10)), kind: kind(named),
                songs: entry.number("trackCount"), apple: Int64(id), art: Discover.packedCover(entry.text("artworkUrl100")) ?? ""
            )
        }

        /// What sort of release the stores' own way of naming one says it is.
        static func kind(_ title: String) -> Kind {
            let title = title.lowercased()
            if title.hasSuffix(" - ep") || title.hasSuffix(" (ep)") { return .ep }
            return ["soundtrack", "original cast", "motion picture"].contains(where: title.contains) ? .soundtrack : .album
        }

        /// An album's title without the " - EP" the stores put behind it.
        static func title(_ named: String) -> String {
            named.lowercased().hasSuffix(" - ep") ? String(named.dropLast(5)) : named
        }

        /// Which of `samples` belongs to each of `songs`: the one of its title, else the one in its place when both list as
        /// many songs, since then they are the same edition under two spellings.
        public static func matched(_ samples: [Sample], to songs: [Song]) -> [Int?] {
            let titles = samples.map { ListenHistory.titleKey($0.title) }
            var taken = Set<Int>()
            var found = songs.map { song -> Int? in
                let wanted = ListenHistory.titleKey(song.title)
                guard let place = titles.indices.first(where: { !taken.contains($0) && titles[$0] == wanted }) else { return nil }
                taken.insert(place)
                return place
            }
            guard samples.count == songs.count else { return found }
            for place in songs.indices where found[place] == nil && !taken.contains(place) { found[place] = place }
            return found
        }

        /// The songs of an album nobody but Apple's stores lists.
        public static func songs(of samples: [Sample]) -> [Song] {
            samples.map { Song(disc: $0.disc, number: $0.number, title: $0.title, seconds: $0.seconds) }
        }
    }
}
