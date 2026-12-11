import Foundation

/// A day MusicBrainz may know only the year or the month of: "1987", "1988-05", "1990-09-24".
public struct PartialDate: Codable, Sendable, Hashable, Comparable {
    public var year: Int
    public var month: Int?
    public var day: Int?

    public init(year: Int, month: Int? = nil, day: Int? = nil) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init?(_ text: String?) {
        guard let text, !text.isEmpty else { return nil }
        let parts = text.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard let year = parts.first ?? nil, year > 0 else { return nil }
        self.year = year
        month = parts.count > 1 ? parts[1].flatMap { (1...12).contains($0) ? $0 : nil } : nil
        day = month != nil && parts.count > 2 ? parts[2].flatMap { (1...31).contains($0) ? $0 : nil } : nil
    }

    public var isComplete: Bool { month != nil && day != nil }

    public static func < (lhs: PartialDate, rhs: PartialDate) -> Bool {
        (lhs.year, lhs.month ?? 0, lhs.day ?? 0) < (rhs.year, rhs.month ?? 0, rhs.day ?? 0)
    }

    /// Whole years from `self` to `later`, nil unless both are complete days.
    public func years(until later: PartialDate) -> Int? {
        guard let month, let day, let laterMonth = later.month, let laterDay = later.day else { return nil }
        let before = (laterMonth, laterDay) < (month, day)
        return max(0, later.year - year - (before ? 1 : 0))
    }
}

/// Whether MusicBrainz files an artist as one person or a group of them.
public enum ArtistKind: String, Codable, Sendable {
    case person
    case group
    case orchestra
    case choir
    case character
    case other

    public var isPersonLike: Bool { self == .person || self == .character }
}

/// One stretch of time someone was in a band.
public struct ArtistSpan: Codable, Sendable, Hashable {
    public var begin: PartialDate?
    public var end: PartialDate?
    public var ended: Bool

    public init(begin: PartialDate?, end: PartialDate?, ended: Bool) {
        self.begin = begin
        self.end = end
        self.ended = ended
    }
}

/// Where a membership stands: still in the band, left it, or undated so nobody can say.
public enum MembershipStatus: String, Codable, Sendable {
    case current
    case former
    case unknown
}

/// A member of a band, or a band someone is in, with what they play and when.
public struct ArtistMember: Codable, Sendable, Hashable, Identifiable {
    public var mbid: String
    public var name: String
    /// Canonical keys (`vocals`, `guitar`, `bass`, `drums`, `keyboards`, `synthesizer`, `piano`, `percussion`,
    /// `turntables`) first in that order, then any other instrument MusicBrainz names, as it names it.
    public var roles: [String]
    public var founder: Bool
    public var spans: [ArtistSpan]
    public var status: MembershipStatus

    public init(mbid: String, name: String, roles: [String], founder: Bool, spans: [ArtistSpan], status: MembershipStatus) {
        self.mbid = mbid
        self.name = name
        self.roles = roles
        self.founder = founder
        self.spans = spans
        self.status = status
    }

    public var id: String { mbid }

    public var firstYear: Int? { spans.compactMap { $0.begin?.year }.min() }

    /// The last year of a membership that ended, nil for a current one or one without an end date.
    public var lastYear: Int? { status == .current ? nil : spans.compactMap { $0.end?.year }.max() }
}

/// The places an artist keeps elsewhere on the web that the page links to, in the order it shows them.
public enum ArtistLinkKind: String, Codable, Sendable, CaseIterable {
    case official
    case bandcamp
    case soundcloud
    case youtube
    case instagram
    case x
    case tiktok
    case facebook
    case bluesky
    case discogs
}

public struct ArtistLink: Codable, Sendable, Hashable {
    public var kind: ArtistLinkKind
    public var url: String

    public init(kind: ArtistLinkKind, url: String) {
        self.kind = kind
        self.url = url
    }
}

/// An artist's life as the hero and the facts tell it.
public enum ArtistLife: Sendable, Equatable {
    /// A person: born when and where, died when, and their age now or at their death when both days are known.
    case person(born: PartialDate?, died: PartialDate?, hasDied: Bool, birthplace: String?, age: Int?)
    /// A group: formed when and where, and when it ended.
    case group(formed: PartialDate?, disbanded: PartialDate?, hasDisbanded: Bool, origin: String?)
}

/// What MusicBrainz knows about an artist that their files do not: who they are, when and where they began, who
/// plays in the band or which bands they play in, their genres and where they live on the web. Mirrors
/// `linux/shared/src/artist/profile.rs`; both decode the same fixtures in `Fixtures/MusicBrainz`.
public struct ArtistProfile: Codable, Sendable, Hashable {
    public static let genreLimit = 6

    public var mbid: String
    public var name: String
    public var kind: ArtistKind
    public var disambiguation: String?
    public var begin: PartialDate?
    public var end: PartialDate?
    public var ended: Bool
    public var area: String?
    public var beginArea: String?
    public var genres: [String]
    public var members: [ArtistMember]
    public var memberOf: [ArtistMember]
    public var links: [ArtistLink]
    public var wikidata: String?

    public init(
        mbid: String,
        name: String,
        kind: ArtistKind,
        disambiguation: String? = nil,
        begin: PartialDate? = nil,
        end: PartialDate? = nil,
        ended: Bool = false,
        area: String? = nil,
        beginArea: String? = nil,
        genres: [String] = [],
        members: [ArtistMember] = [],
        memberOf: [ArtistMember] = [],
        links: [ArtistLink] = [],
        wikidata: String? = nil
    ) {
        self.mbid = mbid
        self.name = name
        self.kind = kind
        self.disambiguation = disambiguation
        self.begin = begin
        self.end = end
        self.ended = ended
        self.area = area
        self.beginArea = beginArea
        self.genres = genres
        self.members = members
        self.memberOf = memberOf
        self.links = links
        self.wikidata = wikidata
    }

    /// The place they began, with the country or region they belong to when that is another name: "Aberdeen,
    /// United States".
    public var origin: String? {
        switch (beginArea, area) {
        case let (begin?, area?) where begin != area: "\(begin), \(area)"
        case let (begin?, _): begin
        case let (nil, area?): area
        default: nil
        }
    }

    /// The hero's and the facts' account of the artist's life, ages counted to `today`.
    public func life(today: PartialDate) -> ArtistLife {
        if kind.isPersonLike {
            let ageUntil = ended ? end : today
            let age = ageUntil.flatMap { begin?.years(until: $0) }
            return .person(born: begin, died: end, hasDied: ended, birthplace: beginArea, age: age)
        }
        return .group(formed: begin, disbanded: end, hasDisbanded: ended, origin: origin)
    }

    /// A group's years together: from the year it formed to the year it ended, nil for a group still going.
    public var activeYears: (start: Int, end: Int?)? {
        guard !kind.isPersonLike, let start = begin?.year else { return nil }
        return (start, end?.year)
    }

    /// The members still in the band, for the hero's "4 members".
    /// The members of a band still going that MusicBrainz does not mark as gone: a member listed with no dates
    /// at all (Beach House's two) still plays in it.
    public var currentMemberCount: Int { ended ? 0 : members.filter { $0.status != .former }.count }

    /// Reads MusicBrainz's `/ws/2/artist/<mbid>?inc=artist-rels+url-rels+genres&fmt=json` answer.
    public static func decode(_ data: Data) -> ArtistProfile? {
        guard let wire = try? JSONDecoder().decode(Wire.Artist.self, from: data), !wire.id.isEmpty else { return nil }
        let relations = wire.relations ?? []
        let ended = wire.lifeSpan?.ended ?? false
        return ArtistProfile(
            mbid: wire.id,
            name: wire.name,
            kind: kind(wire.type),
            disambiguation: wire.disambiguation.flatMap { $0.isEmpty ? nil : $0 },
            begin: PartialDate(wire.lifeSpan?.begin),
            end: PartialDate(wire.lifeSpan?.end),
            ended: ended,
            area: wire.area?.name.flatMap { $0.isEmpty ? nil : $0 },
            beginArea: wire.beginArea?.name.flatMap { $0.isEmpty ? nil : $0 },
            genres: genres(wire.genres ?? []),
            members: memberships(relations, direction: "backward", groupEnded: ended),
            memberOf: memberships(relations, direction: "forward", groupEnded: false),
            links: links(relations),
            wikidata: relations.first { $0.type == "wikidata" && $0.targetType == "url" }?.url.flatMap { wikidataID($0.resource) }
        )
    }

    static func kind(_ type: String?) -> ArtistKind {
        switch type?.lowercased() {
        case "person": .person
        case "group": .group
        case "orchestra": .orchestra
        case "choir": .choir
        case "character": .character
        default: .other
        }
    }

    static func genres(_ genres: [Wire.Genre]) -> [String] {
        genres.sorted { lhs, rhs in
            lhs.count != rhs.count ? lhs.count > rhs.count : lhs.name.unicodeScalars.lexicographicallyPrecedes(rhs.name.unicodeScalars)
        }.prefix(genreLimit).map(\.name)
    }

    static func memberships(_ relations: [Wire.Relation], direction: String, groupEnded: Bool) -> [ArtistMember] {
        var order: [String] = []
        var byID: [String: ArtistMember] = [:]
        var rawRoles: [String: [String]] = [:]
        for relation in relations where relation.type == "member of band" && relation.direction == direction {
            guard let artist = relation.artist, !artist.id.isEmpty else { continue }
            let attributes = relation.attributes ?? []
            let span = ArtistSpan(begin: PartialDate(relation.begin), end: PartialDate(relation.end), ended: relation.ended ?? false)
            var member = byID[artist.id] ?? ArtistMember(mbid: artist.id, name: artist.name, roles: [], founder: false, spans: [], status: .unknown)
            if byID[artist.id] == nil { order.append(artist.id) }
            member.founder = member.founder || attributes.contains("original")
            if !member.spans.contains(span) { member.spans.append(span) }
            byID[artist.id] = member
            rawRoles[artist.id, default: []].append(contentsOf: attributes)
        }
        let members = order.compactMap { id -> ArtistMember? in
            guard var member = byID[id] else { return nil }
            member.roles = ArtistRoles.canonical(rawRoles[id] ?? [])
            member.spans.sort { ($0.begin ?? PartialDate(year: .max)) < ($1.begin ?? PartialDate(year: .max)) }
            member.status = status(member.spans, groupEnded: groupEnded)
            return member
        }
        return members.sorted(by: memberOrder)
    }

    static func status(_ spans: [ArtistSpan], groupEnded: Bool) -> MembershipStatus {
        if !groupEnded, spans.contains(where: { !$0.ended && $0.end == nil && $0.begin != nil }) { return .current }
        if spans.contains(where: { $0.ended || $0.end != nil }) || (groupEnded && spans.contains { $0.begin != nil }) { return .former }
        return .unknown
    }

    /// Current members first, then former ones, each in the order they joined (founders first among those who joined
    /// together); undated memberships last, by name.
    static func memberOrder(_ lhs: ArtistMember, _ rhs: ArtistMember) -> Bool {
        let rank: [MembershipStatus: Int] = [.current: 0, .former: 1, .unknown: 2]
        let left = rank[lhs.status] ?? 2
        let right = rank[rhs.status] ?? 2
        if left != right { return left < right }
        if lhs.status != .unknown {
            let leftStart = lhs.spans.compactMap(\.begin).min() ?? PartialDate(year: .max)
            let rightStart = rhs.spans.compactMap(\.begin).min() ?? PartialDate(year: .max)
            if leftStart != rightStart { return leftStart < rightStart }
            if lhs.founder != rhs.founder { return lhs.founder }
        }
        return lhs.name.unicodeScalars.lexicographicallyPrecedes(rhs.name.unicodeScalars)
    }

    static func links(_ relations: [Wire.Relation]) -> [ArtistLink] {
        var found: [ArtistLinkKind: String] = [:]
        for relation in relations where relation.targetType == "url" && relation.ended != true {
            guard let resource = relation.url?.resource, resource.hasPrefix("https://") || resource.hasPrefix("http://") else { continue }
            guard let kind = linkKind(type: relation.type, url: resource), found[kind] == nil else { continue }
            found[kind] = resource
        }
        return ArtistLinkKind.allCases.compactMap { kind in found[kind].map { ArtistLink(kind: kind, url: $0) } }
    }

    static func linkKind(type: String, url: String) -> ArtistLinkKind? {
        switch type {
        case "official homepage": return .official
        case "bandcamp": return .bandcamp
        case "soundcloud": return .soundcloud
        case "youtube": return .youtube
        case "discogs": return .discogs
        case "social network":
            let host = host(of: url)
            let kinds: [(String, ArtistLinkKind)] = [
                ("instagram.com", .instagram), ("twitter.com", .x), ("x.com", .x), ("tiktok.com", .tiktok),
                ("facebook.com", .facebook), ("bsky.app", .bluesky),
            ]
            return kinds.first { host == $0.0 || host.hasSuffix("." + $0.0) }?.1
        default: return nil
        }
    }

    static func host(of url: String) -> String {
        let afterScheme = url.components(separatedBy: "://").dropFirst().first ?? url
        return String(afterScheme.prefix { $0 != "/" && $0 != "?" && $0 != "#" && $0 != ":" }).lowercased()
    }

    static func wikidataID(_ url: String) -> String? {
        guard let last = url.split(separator: "/").last, last.hasPrefix("Q"), last.dropFirst().allSatisfy(\.isNumber), last.count > 1 else { return nil }
        return String(last)
    }

    enum Wire {
        struct Artist: Decodable {
            var id: String
            var name: String
            var type: String?
            var disambiguation: String?
            var lifeSpan: LifeSpan?
            var area: Area?
            var beginArea: Area?
            var genres: [Genre]?
            var relations: [Relation]?

            enum CodingKeys: String, CodingKey {
                case id, name, type, disambiguation, area, genres, relations
                case lifeSpan = "life-span"
                case beginArea = "begin-area"
            }
        }

        struct LifeSpan: Decodable {
            var begin: String?
            var end: String?
            var ended: Bool?
        }

        struct Area: Decodable {
            var name: String?
        }

        struct Genre: Decodable {
            var name: String
            var count: Int
        }

        struct Relation: Decodable {
            var type: String
            var direction: String?
            var targetType: String?
            var begin: String?
            var end: String?
            var ended: Bool?
            var attributes: [String]?
            var artist: RelatedArtist?
            var url: RelatedURL?

            enum CodingKeys: String, CodingKey {
                case type, direction, begin, end, ended, attributes, artist, url
                case targetType = "target-type"
            }
        }

        struct RelatedArtist: Decodable {
            var id: String
            var name: String
        }

        struct RelatedURL: Decodable {
            var resource: String
        }
    }
}

/// MusicBrainz's membership attributes as the page names them.
public enum ArtistRoles {
    /// The instruments the page has its own words for, in the order it lists them.
    public static let known = ["vocals", "guitar", "bass", "drums", "keyboards", "synthesizer", "piano", "percussion", "turntables"]

    static let aliases: [String: String] = [
        "vocals": "vocals", "vocal": "vocals", "lead vocals": "vocals", "background vocals": "vocals", "other vocals": "vocals",
        "guitar": "guitar", "electric guitar": "guitar", "acoustic guitar": "guitar", "rhythm guitar": "guitar",
        "lead guitar": "guitar", "slide guitar": "guitar", "classical guitar": "guitar", "twelve-string guitar": "guitar",
        "bass": "bass", "bass guitar": "bass", "electric bass guitar": "bass", "acoustic bass guitar": "bass",
        "double bass": "bass", "fretless bass": "bass",
        "drums": "drums", "drums (drum set)": "drums", "drum set": "drums",
        "keyboard": "keyboards", "keyboards": "keyboards",
        "synthesizer": "synthesizer",
        "piano": "piano", "grand piano": "piano", "electric piano": "piano", "upright piano": "piano",
        "percussion": "percussion",
        "turntables": "turntables", "turntable": "turntables",
    ]

    /// Attributes that say how someone was in a band, not what they played.
    static let ignored: Set<String> = [
        "original", "additional", "principal", "minor", "guest", "membranophone", "idiophone", "aerophone",
        "chordophone", "electrophone",
    ]

    public static func canonical(_ attributes: [String]) -> [String] {
        var known = Set<String>()
        var others: [String] = []
        for attribute in attributes {
            let lowered = attribute.lowercased()
            guard !ignored.contains(lowered) else { continue }
            if let key = aliases[lowered] {
                known.insert(key)
            } else if !others.contains(lowered) {
                others.append(lowered)
            }
        }
        return Self.known.filter(known.contains) + others
    }
}
