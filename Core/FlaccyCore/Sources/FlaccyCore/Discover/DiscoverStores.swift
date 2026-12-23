import Foundation

extension Discover {

    /// What a store gives.
    public enum Gives: Sendable, Hashable {
        case lossless
        case compressed
        /// Free and lossless, as the Internet Archive has them.
        case free
        case discs
    }

    public struct Store: Sendable, Hashable {
        public let key: String
        public let name: String
        public let gives: Gives
        /// The address of a search there, the words following it. Empty for one that is only named when it has the album.
        let search: String

        static let all = [
            Store(key: "bandcamp", name: "Bandcamp", gives: .lossless, search: "https://bandcamp.com/search?item_type=a&q="),
            Store(key: "qobuz", name: "Qobuz", gives: .lossless, search: "https://www.qobuz.com/search?q="),
            Store(key: "apple", name: "iTunes Store", gives: .compressed, search: ""),
            Store(key: "7digital", name: "7digital", gives: .lossless, search: ""),
            Store(key: "hdtracks", name: "HDtracks", gives: .lossless, search: ""),
            Store(key: "prostudio", name: "ProStudioMasters", gives: .lossless, search: ""),
            Store(key: "highresaudio", name: "HIGHRESAUDIO", gives: .lossless, search: ""),
            Store(key: "bleep", name: "Bleep", gives: .lossless, search: ""),
            Store(key: "boomkat", name: "Boomkat", gives: .lossless, search: ""),
            Store(key: "beatport", name: "Beatport", gives: .lossless, search: ""),
            Store(key: "juno", name: "Juno Download", gives: .lossless, search: ""),
            Store(key: "presto", name: "Presto Music", gives: .lossless, search: ""),
            Store(key: "nativedsd", name: "NativeDSD", gives: .lossless, search: ""),
            Store(key: "ototoy", name: "OTOTOY", gives: .lossless, search: ""),
            Store(key: "mora", name: "mora", gives: .lossless, search: ""),
            Store(key: "archive", name: "Internet Archive", gives: .free, search: ""),
            Store(key: "discogs", name: "Discogs", gives: .discs, search: "https://www.discogs.com/search/?type=master&q="),
        ]
    }

    /// A line of the Get It sheet.
    public struct Offer: Sendable, Hashable {
        public let store: Store
        public let url: URL
        /// Whether the address is the album's own page and not a search for it.
        public let isExact: Bool
    }

    /// Where an album can be had, in the order they are shown: the stores that have a page for it before those that are
    /// searched, files before discs. Flaccy names no price and takes no part in the sale. `apple` is its id in Apple's
    /// stores and `country` the person's own, in two letters.
    public static func offers(title: String, credit: String, apple: Int64, country: String, pages: [StorePage]) -> [Offer] {
        let words = encoded("\(credit) \(title)")
        let found = Store.all.compactMap { store -> Offer? in
            var page = pages.first { $0.store == store.key }?.url
            if page == nil, store.key == "apple", apple > 0 {
                page = "https://geo.itunes.apple.com/\((country.isEmpty ? "us" : country).lowercased())/album/id\(apple)?app=itunes"
            }
            if let page, let url = URL(string: page) { return Offer(store: store, url: url, isExact: true) }
            guard !store.search.isEmpty, let url = URL(string: store.search + words) else { return nil }
            return Offer(store: store, url: url, isExact: false)
        }
        return found.enumerated().sorted { one, other in
            func rank(_ offer: Offer) -> Int { (offer.store.gives == .discs ? 2 : 0) + (offer.isExact ? 0 : 1) }
            return (rank(one.element), one.offset) < (rank(other.element), other.offset)
        }.map(\.element)
    }

    /// Words as an address carries them.
    private static func encoded(_ words: String) -> String {
        words.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")) ?? ""
    }
}
