import Foundation

/// A picture found online that could stand behind Now Playing.
public struct BackdropPicture: Hashable, Identifiable, Sendable {

    public let id: String
    /// A few dozen kilobytes, for the tile and for the first moment behind the player.
    public let thumbnail: URL
    public let full: URL
    public let title: String
    public let author: String
    public let source: String
    public let page: String

    public init(id: String, thumbnail: URL, full: URL, title: String, author: String, source: String, page: String) {
        self.id = id
        self.thumbnail = thumbnail
        self.full = full
        self.title = title
        self.author = author
        self.source = source
        self.page = page
    }

    public var credit: String {
        [author, source].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Finds pictures for the player's background in catalogs that ask for no key and no money: Deezer's artist portraits, the
/// pictures in an artist's Wikipedia article, Wikimedia Commons, and Openverse, which searches Flickr.
///
/// Commons is asked twice: for the files it has sorted under the words, which it always answers, and for what its search
/// finds, which it often turns away as too busy.
/// Openverse answers ten searches a day for each address, so it is asked last and only when the others found little.
public enum BackdropSearch {

    public enum Catalog: Int, CaseIterable, Sendable {
        case deezer
        case wikipedia
        case category
        case commons
        case openverse

        /// The ones every search asks at once.
        public static let first: [Catalog] = [.deezer, .wikipedia, .category, .commons]
    }

    /// Fewer pictures than this and Openverse is asked too.
    public static let enough = 12
    public static let most = 60
    /// The longer side a picture is loaded at, which fills a phone or an iPad behind the colors.
    public static let fullPixels = 1920

    private static let thumbnailPixels = 330
    private static let leastPixels = 600
    private static let widestShape = 2.6
    private static let commonsName = "Wikimedia Commons"

    /// What `catalog` is asked for `words`.
    public static func request(_ words: String, from catalog: Catalog) -> URL? {
        switch catalog {
        case .deezer:
            url("https://api.deezer.com/search/artist", [("q", words), ("limit", "10")])
        case .wikipedia:
            url("https://en.wikipedia.org/w/api.php", mediaWiki + [
                ("redirects", "1"), ("generator", "images"), ("gimlimit", "50"),
                ("titles", ([words] + ["band", "musician", "singer", "rapper"].map { "\(words) (\($0))" })
                    .map { $0.replacingOccurrences(of: "|", with: " ") }.joined(separator: "|")),
            ])
        case .category:
            url("https://commons.wikimedia.org/w/api.php", mediaWiki + [
                ("generator", "categorymembers"), ("gcmtype", "file"), ("gcmlimit", "40"), ("gcmtitle", "Category:\(words)"),
            ])
        case .commons:
            url("https://commons.wikimedia.org/w/api.php", mediaWiki + [
                ("generator", "search"), ("gsrnamespace", "6"), ("gsrlimit", "40"),
                ("gsrsearch", "filetype:bitmap \(words)"),
            ])
        case .openverse:
            url("https://api.openverse.org/v1/images/", [
                ("q", words), ("page_size", "20"), ("mature", "false"), ("excluded_source", "wikimedia"),
            ])
        }
    }

    /// The pictures in `answer`, nil when the catalog did not really answer. Wikimedia says it is too busy with a 200.
    /// `artist` is given while `words` are still the artist's name, and leaves namesakes' portraits out.
    public static func pictures(in answer: Data, from catalog: Catalog, words: String, artist: String?) -> [BackdropPicture]? {
        switch catalog {
        case .deezer: deezer(answer, words: words, artist: artist)
        case .wikipedia: wikimedia(answer).map { naming(artist, first: $0) }
        case .category, .commons: wikimedia(answer)
        case .openverse: openverse(answer)
        }
    }

    /// The catalogs' answers in one list, each picture once.
    public static func merged(_ answers: [Catalog: [BackdropPicture]]) -> [BackdropPicture] {
        var seen = Set<String>()
        let all = Catalog.allCases.flatMap { answers[$0] ?? [] }.filter { seen.insert($0.id).inserted }
        return Array(all.prefix(most))
    }

    private static let mediaWiki = [
        ("action", "query"), ("format", "json"), ("formatversion", "2"), ("prop", "imageinfo"),
        ("iiprop", "url|size|mime|extmetadata"), ("iiextmetadatafilter", "Artist"), ("iiurlwidth", "\(thumbnailPixels)"),
    ]

    private static func url(_ address: String, _ items: [(String, String)]) -> URL? {
        guard var components = URLComponents(string: address) else { return nil }
        components.queryItems = items.map { URLQueryItem(name: $0.0, value: $0.1) }
        let query = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components.percentEncodedQuery = query
        return components.url
    }

    /// A picture too small to fill a screen, or a banner that would show a sliver of itself, is no background.
    private static func fits(width: Int, height: Int) -> Bool {
        guard min(width, height) >= leastPixels / 2, max(width, height) >= leastPixels else { return false }
        return Double(max(width, height)) / Double(min(width, height)) <= widestShape
    }

    /// Deezer fills its list with artists it finds similar, who are nobody the words name, and with namesakes who mostly have
    /// no picture but a drawn head, so of each name only the best known stays.
    private static func deezer(_ answer: Data, words: String, artist: String?) -> [BackdropPicture]? {
        guard let reply = try? JSONDecoder().decode(DeezerReply.self, from: answer) else { return nil }
        let asked = spaced(words), wanted = artist.map(ArtistNames.key)
        var best = [String: DeezerReply.Artist]()
        for artist in reply.data {
            let name = spaced(artist.name)
            guard wanted.map({ $0 == ArtistNames.key(artist.name) }) ?? asked.contains(name) else { continue }
            if (artist.nb_fan ?? 0) > (best[name]?.nb_fan ?? -1) { best[name] = artist }
        }
        let artists = best.values.sorted { ($0.nb_fan ?? 0) > ($1.nb_fan ?? 0) }.prefix(wanted == nil ? best.count : 1)
        return artists.compactMap { artist in
            guard let small = artist.picture_big, let large = artist.picture_xl, !large.contains("/artist//"),
                  let thumbnail = URL(string: small),
                  let full = URL(string: large.replacingOccurrences(of: "/1000x1000-", with: "/1900x1900-"))
            else { return nil }
            return BackdropPicture(
                id: "deezer-\(artist.id)", thumbnail: thumbnail, full: full, title: artist.name, author: "",
                source: "Deezer", page: artist.link ?? ""
            )
        }
    }

    /// The words of a text in lower case with one space around each, so a name is only found where it stands whole.
    private static func spaced(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return " \(folded.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")) "
    }

    private static func wikimedia(_ answer: Data) -> [BackdropPicture]? {
        guard let reply = try? JSONDecoder().decode(WikimediaReply.self, from: answer), reply.error == nil else { return nil }
        let pages = (reply.query?.pages ?? []).sorted { ($0.index ?? 0) < ($1.index ?? 0) }
        return pages.compactMap { page in
            guard let info = page.imageinfo?.first, info.mime == "image/jpeg",
                  let width = info.width, let height = info.height, fits(width: width, height: height),
                  let small = info.thumburl.flatMap(withoutQuery), let original = info.url.flatMap(withoutQuery),
                  let thumbnail = URL(string: small), let full = URL(string: sized(small, original: original, width: width))
            else { return nil }
            return BackdropPicture(
                id: page.title, thumbnail: thumbnail, full: full, title: name(ofFile: page.title),
                author: plain(info.extmetadata?.author ?? ""), source: commonsName, page: info.descriptionurl ?? ""
            )
        }
    }

    /// The copy at `fullPixels` across, one of the widths Wikimedia keeps ready, or the original when that is no wider.
    private static func sized(_ thumbnail: String, original: String, width: Int) -> String {
        width > fullPixels ? thumbnail.replacingOccurrences(of: "/\(thumbnailPixels)px-", with: "/\(fullPixels)px-") : original
    }

    private static func withoutQuery(_ address: String) -> String? {
        address.split(separator: "?", maxSplits: 1).first.map(String.init)
    }

    /// "File:Radiohead New Jersey 2012.jpg" is "Radiohead New Jersey 2012".
    private static func name(ofFile title: String) -> String {
        let file = title.split(separator: ":", maxSplits: 1).last.map(String.init) ?? title
        guard let dot = file.lastIndex(of: ".") else { return file }
        return String(file[..<dot])
    }

    /// An article shows other people and places too, so the files that name the artist come first.
    private static func naming(_ artist: String?, first pictures: [BackdropPicture]) -> [BackdropPicture] {
        guard let artist, case let name = LibraryHygiene.normalize(artist), !name.isEmpty else { return pictures }
        let isNamed = { (picture: BackdropPicture) in LibraryHygiene.normalize(picture.title).contains(name) }
        return pictures.filter(isNamed) + pictures.filter { !isNamed($0) }
    }

    /// Wikimedia writes authors as HTML.
    static func plain(_ html: String) -> String {
        var text = html.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        for (entity, sign) in [("&quot;", "\""), ("&#039;", "'"), ("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: sign)
        }
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.count > longestAuthor ? text.prefix(longestAuthor).trimmingCharacters(in: .whitespaces) + "…" : text
    }

    private static let longestAuthor = 60

    private static func openverse(_ answer: Data) -> [BackdropPicture]? {
        guard let reply = try? JSONDecoder().decode(OpenverseReply.self, from: answer) else { return nil }
        return reply.results.compactMap { item in
            guard fits(width: item.width ?? leastPixels, height: item.height ?? leastPixels),
                  let small = item.thumbnail, let thumbnail = URL(string: small),
                  let large = item.url, let full = URL(string: large), full.scheme == "https"
            else { return nil }
            return BackdropPicture(
                id: "openverse-\(item.id)", thumbnail: thumbnail, full: full, title: item.title ?? "",
                author: plain(item.creator ?? ""), source: item.source == "flickr" ? "Flickr" : "Openverse",
                page: item.foreign_landing_url ?? ""
            )
        }
    }

    private struct DeezerReply: Decodable {
        struct Artist: Decodable {
            let id: Int
            let name: String
            let link: String?
            let nb_fan: Int?
            let picture_big: String?
            let picture_xl: String?
        }
        let data: [Artist]
    }

    private struct WikimediaReply: Decodable {
        struct Failure: Decodable { let code: String? }
        struct Value: Decodable { let value: String? }
        /// A file without an author carries an empty list here instead of an object.
        struct Metadata: Decodable {
            let author: String?

            private enum CodingKeys: String, CodingKey { case author = "Artist" }

            init(from decoder: any Decoder) throws {
                let values = try? decoder.container(keyedBy: CodingKeys.self)
                author = (try? values?.decodeIfPresent(Value.self, forKey: .author))?.value
            }
        }
        struct Info: Decodable {
            let url: String?
            let descriptionurl: String?
            let thumburl: String?
            let width: Int?
            let height: Int?
            let mime: String?
            let extmetadata: Metadata?
        }
        struct Page: Decodable {
            let title: String
            let index: Int?
            let imageinfo: [Info]?
        }
        struct Query: Decodable { let pages: [Page]? }
        let query: Query?
        let error: Failure?
    }

    private struct OpenverseReply: Decodable {
        struct Item: Decodable {
            let id: String
            let title: String?
            let creator: String?
            let url: String?
            let thumbnail: String?
            let source: String?
            let foreign_landing_url: String?
            let width: Int?
            let height: Int?
        }
        let results: [Item]
    }
}
