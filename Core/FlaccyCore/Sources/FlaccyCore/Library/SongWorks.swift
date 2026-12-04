import Foundation

/// One song across every release that carries it: the work key that folds live, snippet, remix and remaster copies
/// together, the automatic pick of the copy that represents the song, and the person's own pick when the automatic
/// one is not the version they mean. Mirrored in Rust as `linux/library/src/song_work.rs`; `SongWorksTests` holds the
/// Rust tests' own cases.
///
/// A duplicate file is the same recording twice (`LibraryHygiene.collapsingDuplicateSongs`); two versions of a work
/// are both kept, and only the preferred one stands for the song on artist pages, the Songs list and stations.
public struct SongWorks: Sendable {

    /// The decorations that do not make a different work: a live take, a snippet, a remix, a demo, a remaster.
    public static let workKeywords: Set<String> = [
        "remaster", "remastered", "remasters", "mono", "stereo", "explicit", "clean", "deluxe", "edition", "bonus",
        "reissue", "reissued", "expanded", "anniversary", "feat", "featuring", "ft.", "snippet", "live", "demo",
        "acoustic", "instrumental", "remix", "remixes", "remixed", "mix", "edit", "radio", "extended", "version",
    ]

    private static let titleFeatureClauses = [" feat. ", " feat ", " ft. ", " featuring "]

    /// A title too generic to mean the same work across two releases: an "Intro" on a mixtape and an "Intro" on the
    /// debut are different tracks.
    private static let genericTitles: Set<String> = [
        "intro", "outro", "interlude", "skit", "untitled", "prelude", "postlude", "silence", "bonus", "hidden",
    ]

    private static let titlePenalties: [(needle: String, penalty: Int, reason: String)] = [
        ("snippet", 180, "snippet"), ("freestyle", 90, "freestyle"), ("demo", 60, "demo"),
        ("acoustic", 45, "acoustic"), ("instrumental", 45, "instrumental"), ("live", 45, "live"),
        ("rehearsal", 60, "rehearsal"), ("interlude", 80, "interlude"), ("skit", 80, "skit"),
        ("remix", 25, "remix"), ("remixed", 25, "remix"), ("edit", 15, "edit"), ("extended", 10, "extended"),
    ]

    public enum ReleaseKind: Sendable, Equatable {
        case studio, live, mixtape, compilation, soundtrack, single, ep, bonus

        var score: Int {
            switch self {
            case .studio: 45
            case .single: 25
            case .ep: 20
            case .soundtrack: 5
            case .compilation: -25
            case .mixtape: -30
            case .bonus: -35
            case .live: -50
            }
        }
    }

    /// One copy of a song as the ranking sees it. `id` is whatever the caller keys a track by (Apple: the file URL's
    /// absolute string); `path` is the file's path, whose folders can say "Live Albums" or "Mixtapes".
    public struct Copy: Sendable, Hashable {
        public let id: String
        public let title: String
        public let artist: String
        public let album: String
        public let year: String?
        public let path: String
        public let duration: TimeInterval
        public let codec: String?
        public let bitDepth: Int?
        public let sampleRate: Int?
        public let loved: Bool
        public let playCount: Int

        public init(
            id: String, title: String, artist: String, album: String, year: String?, path: String,
            duration: TimeInterval, codec: String?, bitDepth: Int?, sampleRate: Int?, loved: Bool, playCount: Int
        ) {
            self.id = id
            self.title = title
            self.artist = artist
            self.album = album
            self.year = year
            self.path = path
            self.duration = duration
            self.codec = codec
            self.bitDepth = bitDepth
            self.sampleRate = sampleRate
            self.loved = loved
            self.playCount = playCount
        }
    }

    public struct Version: Sendable {
        public let copy: Copy
        public let kind: ReleaseKind
        public fileprivate(set) var score: Int
        public fileprivate(set) var reasons: [String]
    }

    public struct Work: Sendable {
        public let key: String
        public let title: String
        public let artist: String
        public let versions: [Version]
        public let preferred: String
        public let automatic: String
        public let userChosen: Bool
        public let playCount: Int

        public var preferredVersion: Version {
            versions.first { $0.copy.id == preferred } ?? versions[0]
        }

        public var automaticVersion: Version {
            versions.first { $0.copy.id == automatic } ?? versions[0]
        }

        fileprivate func rank(of id: String) -> Int {
            versions.firstIndex { $0.copy.id == id } ?? Int.max
        }
    }

    public let works: [Work]
    private let byKey: [String: Int]
    private let byID: [String: Int]

    public static let empty = SongWorks(copies: [], overrides: [:])

    /// Every work in `copies`, ranked. `overrides` is the person's choice: work key to copy id; a choice whose copy
    /// is gone falls back to the automatic pick.
    public init(copies: [Copy], overrides: [String: String]) {
        var grouped: [String: [Copy]] = [:]
        var order: [String] = []
        for copy in copies {
            let key = Self.workKey(title: copy.title, artist: copy.artist, id: copy.id)
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(copy)
        }
        var works: [Work] = []
        works.reserveCapacity(order.count)
        for key in order {
            works.append(Self.work(key: key, members: grouped[key] ?? [], override: overrides[key]))
        }
        let collation = LibraryCollation.current
        works.sort { lhs, rhs in
            let lTitle = collation.key(lhs.title), rTitle = collation.key(rhs.title)
            if lTitle != rTitle { return lTitle < rTitle }
            return collation.key(lhs.artist) < collation.key(rhs.artist)
        }
        var byKey: [String: Int] = [:]
        var byID: [String: Int] = [:]
        for (index, work) in works.enumerated() {
            byKey[work.key] = index
            for version in work.versions { byID[version.copy.id] = index }
        }
        self.works = works
        self.byKey = byKey
        self.byID = byID
    }

    /// The works worth showing a person: two or more copies.
    public var worksWithCopies: [Work] {
        works.filter { $0.versions.count > 1 }
    }

    public func work(forID id: String) -> Work? {
        byID[id].map { works[$0] }
    }

    public func work(forKey key: String) -> Work? {
        byKey[key].map { works[$0] }
    }

    public func isPreferred(_ id: String) -> Bool {
        work(forID: id)?.preferred == id
    }

    /// The id of the copy that stands for `id`'s work, whether the person chose it or the automatic pick did.
    public func preferredID(for id: String) -> String? {
        work(forID: id)?.preferredVersion.copy.id
    }

    /// The ids a Clean Library list hides: every copy of a work but one. A copy in `keeping` stays first, then the
    /// preferred copy when it is in `ids`; when neither is (a filtered list, a pool without it), the best copy present
    /// survives.
    public func hiddenIDs(in ids: [String], keeping: Set<String> = []) -> Set<String> {
        hidden(in: ids, keeping: keeping)
    }

    /// `ids` with one copy per work, in their order. An id in `preferring` stays as its work's copy; otherwise the
    /// preferred copy wins, then the best one present.
    public func uniquePool(_ ids: [String], preferring: Set<String> = []) -> [String] {
        let hidden = hidden(in: ids, keeping: preferring)
        return ids.filter { !hidden.contains($0) }
    }

    /// Resolves chart or history names to the preferred copy of each work, in the names' order and once per work.
    /// `owned` is the pool the caller is willing to play (an artist's songs, say); a work whose preferred copy is not
    /// in it plays its best copy that is. The exact full title wins over a folded title key, so "Intro feat. John
    /// Legend" is never the bare "Intro".
    public func resolve(names: [String], owned: [String]) -> [String] {
        let ownedSet = Set(owned)
        var byTitle: [String: [Int]] = [:]
        var byExact: [String: Int] = [:]
        for id in owned {
            guard let index = byID[id] else { continue }
            let title = works[index].title
            byTitle[ListenHistory.titleKey(title), default: []].append(index)
            if byExact[LibraryHygiene.normalize(title)] == nil { byExact[LibraryHygiene.normalize(title)] = index }
        }
        var seen = Set<String>()
        var result: [String] = []
        for name in names {
            let exact = LibraryHygiene.normalize(TrackTitle.display(name, trackNumber: 0))
            let index = byExact[exact] ?? byTitle[ListenHistory.titleKey(name)]?.max { works[$0].playCount < works[$1].playCount }
            guard let index, seen.insert(works[index].key).inserted else { continue }
            let work = works[index]
            let preferred = work.preferredVersion.copy.id
            if ownedSet.contains(preferred) {
                result.append(preferred)
            } else if let fallback = work.versions.first(where: { ownedSet.contains($0.copy.id) }) {
                result.append(fallback.copy.id)
            }
        }
        return result
    }

    /// The stable identity of a song across its releases: lead artist and the title with its version decoration
    /// removed. A generic title is scoped to its own copy so two intros are never one work.
    public static func workKey(title: String, artist: String, id: String) -> String {
        let base = workTitle(title)
        let artistKey = LibraryHygiene.artistKey(artist)
        return genericTitles.contains(base) ? "\(artistKey)\u{0}\(base)\u{0}\(id)" : "\(artistKey)\u{0}\(base)"
    }

    public static func workTitle(_ title: String) -> String {
        let lowered = title.lowercased()
        let cut = titleFeatureClauses.compactMap { lowered.range(of: $0)?.lowerBound }.min() ?? lowered.endIndex
        let base = LibraryHygiene.baseTitle(String(lowered[..<cut]), keywords: workKeywords)
        return base.isEmpty ? LibraryHygiene.normalize(title) : base
    }

    /// What kind of release an album is, from its title and the folders its file sits in.
    public static func releaseKind(album: String, path: String) -> ReleaseKind {
        let title = album.lowercased()
        let path = path.lowercased()
        let haystack = "\(title) \(path)"
        let has = { (needle: String) in haystack.contains(needle) }
        let liveFolder = path.split(separator: "/").contains { $0 == "live" || $0 == "live albums" || $0.hasPrefix("live ") }
        if has("live album") || liveFolder || title.contains("live at") || title.contains("live from")
            || has("unplugged") || has("storytellers") || has(" in concert") {
            return .live
        }
        if path.contains("mixtape") || has("mixtape") || has("mixtapes") { return .mixtape }
        if has("soundtrack") || has("original score") || has("music from") || has(" ost") || has("(ost") { return .soundtrack }
        if has("greatest hits") || has("best of") || has("anthology") || has("compilation") || has("collection")
            || has("essential") {
            return .compilation
        }
        if has("bonus") { return .bonus }
        if title.hasSuffix(" - single") || title.hasSuffix(" (single)") { return .single }
        if title.hasSuffix(" - ep") || title.hasSuffix(" (ep)") || title == "ep" { return .ep }
        return .studio
    }

    private static func work(key: String, members: [Copy], override: String?) -> Work {
        var versions = members.map { Version(copy: $0, kind: releaseKind(album: $0.album, path: $0.path), score: 0, reasons: []) }
        let highest = versions.map(\.copy.duration).max() ?? 0
        let earliestStudioYear = versions.filter { $0.kind == .studio }.compactMap { year(of: $0.copy.year) }.min()
        for index in versions.indices {
            let (score, reasons) = score(versions[index], highest: highest, earliestStudioYear: earliestStudioYear)
            versions[index].score = score
            versions[index].reasons = reasons
        }
        versions.sort(by: ranksAbove)
        let automatic = versions[0].copy.id
        let chosen = override.flatMap { id in versions.contains { $0.copy.id == id } ? id : nil }
        let preferred = chosen ?? automatic
        let representative = versions.first { $0.copy.id == preferred } ?? versions[0]
        return Work(
            key: key,
            title: representative.copy.title,
            artist: representative.copy.artist,
            versions: versions,
            preferred: preferred,
            automatic: automatic,
            userChosen: chosen != nil,
            playCount: versions.reduce(0) { $0 + $1.copy.playCount }
        )
    }

    /// Higher score first, then the longer copy, then the better file, then the path, so the order never depends on
    /// the order the library listed them in.
    private static func ranksAbove(_ lhs: Version, _ rhs: Version) -> Bool {
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        if lhs.copy.duration != rhs.copy.duration { return lhs.copy.duration > rhs.copy.duration }
        let lQuality = qualityScalar(lhs.copy), rQuality = qualityScalar(rhs.copy)
        if lQuality != rQuality { return lQuality > rQuality }
        return lhs.copy.id < rhs.copy.id
    }

    private static func qualityScalar(_ copy: Copy) -> Int {
        (LibraryHygiene.isLossless(copy.codec) ? 1_000_000 : 0) + (copy.bitDepth ?? 0) * 1_000 + (copy.sampleRate ?? 0)
    }

    private static func score(_ version: Version, highest: TimeInterval, earliestStudioYear: Int?) -> (Int, [String]) {
        let copy = version.copy
        let title = copy.title.lowercased()
        let album = copy.album.lowercased()
        var score = version.kind.score
        var reasons: [String] = []
        if version.kind == .studio, year(of: copy.year) == earliestStudioYear {
            score += 18
            reasons.append("original release")
        }
        if highest >= 120 {
            if copy.duration < 60 {
                score -= 160
                reasons.append("short excerpt")
            } else if copy.duration < 90 {
                score -= 120
                reasons.append("short version")
            } else if copy.duration >= highest * 0.9 {
                score += 12
                reasons.append("full length")
            }
        }
        if copy.duration < 30 { score -= 200 }
        for (needle, penalty, reason) in titlePenalties where title.contains(needle) || (needle == "live" && album.contains("live")) {
            score -= penalty
            if reason == "live" && version.kind == .live { continue }
            if !reasons.contains(reason) { reasons.append(reason) }
        }
        if LibraryHygiene.isLossless(copy.codec) {
            score += 25
            reasons.append("lossless")
        }
        if let depth = copy.bitDepth, depth > 16 { score += min(depth - 16, 8) * 2 }
        if let rate = copy.sampleRate {
            if rate >= 96_000 { score += 8 } else if rate >= 48_000 { score += 3 }
        }
        if copy.loved {
            score += 40
            reasons.append("loved")
        }
        if copy.playCount > 0 {
            score += min(copy.playCount, 10)
            reasons.append("played")
        }
        return (score, reasons)
    }

    private static func year(of value: String?) -> Int? {
        guard let text = value?.trimmingCharacters(in: .whitespaces), text.count >= 4 else { return nil }
        return Int(text.prefix(4))
    }

    private func hidden(in ids: [String], keeping: Set<String>) -> Set<String> {
        var groups: [Int: [String]] = [:]
        for id in ids {
            if let index = byID[id] { groups[index, default: []].append(id) }
        }
        var hidden = Set<String>()
        for (index, members) in groups where members.count > 1 {
            let work = works[index]
            let keeper = members.first { keeping.contains($0) }
                ?? members.first { $0 == work.preferred }
                ?? members.min { work.rank(of: $0) < work.rank(of: $1) }
            guard let keeper else { continue }
            for member in members where member != keeper { hidden.insert(member) }
        }
        return hidden
    }
}
