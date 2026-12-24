import FlaccyCore
import Foundation
import MidgarCore

/// What an artist page learns after it opens, in the order it learns it. The library's own records, songs and
/// covers render at once; these fill in as the history, Last.fm, MusicBrainz and Wikipedia answer.
nonisolated enum ArtistPageArrival: Sendable {
    case listening(ArtistListening)
    case popular([String])
    case tags([String])
    case similar([String])
    case lastFM(bio: String?, listeners: Int?, plays: Int?)
    case profile(ArtistProfileRecord)
}

/// Starts every lookup an artist page needs at once and hands each answer over as it lands. The page of a name that is
/// nobody's, "Unknown Artist" or "Various Artists", is made of the library alone.
nonisolated enum ArtistPageLoader {
    static let popularFetch = 40
    static let similarLimit = 12

    private static var nothingKnown: [ArtistPageArrival] {
        [
            .popular([]), .tags([]), .similar([]), .lastFM(bio: nil, listeners: nil, plays: nil),
            .profile(ArtistProfileRecord(outcome: .missing, fetchedAt: Date())),
        ]
    }

    static func arrivals(artist: String, mbid: String?, records: [String]) -> AsyncStream<ArtistPageArrival> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                await withTaskGroup(of: Void.self) { group in
                    group.addTask {
                        if let listening = try? DatabaseManager.shared.artistListening(artist: artist) {
                            continuation.yield(.listening(listening))
                        }
                    }
                    guard mbid != nil || CatalogMatch.isSomebody(artist) else {
                        nothingKnown.forEach { continuation.yield($0) }
                        return
                    }
                    group.addTask {
                        let popular = await DetailEnrichmentCache.shared.topTracks(artist: artist, limit: popularFetch)
                        continuation.yield(.popular(popular.map(\.name)))
                    }
                    group.addTask {
                        continuation.yield(.tags(await DetailEnrichmentCache.shared.topTags(artist: artist)))
                    }
                    group.addTask {
                        let similar = await SimilarArtistService.shared.similarArtistsInLibrary(toArtist: artist)
                        continuation.yield(.similar(similar.prefix(similarLimit).map(\.name)))
                    }
                    group.addTask {
                        let info = await LastFMService.shared.fetchArtistInfo(artist: artist)
                        continuation.yield(.lastFM(bio: info?.bio.flatMap(ArtistPageCopy.plainBio), listeners: info?.listeners, plays: info?.playCount))
                    }
                    group.addTask {
                        let record = await ArtistProfileService.shared.profile(artist: artist, mbid: mbid, records: records)
                        continuation.yield(.profile(record))
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// An artist's records and songs as the page arranges them, worked out from the library alone.
nonisolated struct ArtistPageLibrary: Sendable {
    let artist: String
    let credited: [Album]
    let appearsOn: [Album]
    let kinds: [String: ReleaseKind]
    let owned: [Track]
    let latest: Album?
    let favourite: Album?

    init(artist: String, among albums: [Album]) {
        let (credited, appearsOn) = AlbumLookup.records(of: artist, in: albums)
        self.artist = artist
        let releases = credited.map(Self.release)
        let order = ArtistDiscography.newestFirst(releases)
        self.credited = order.map { credited[$0] }
        self.appearsOn = ArtistDiscography.newestFirst(appearsOn.map(Self.release)).map { appearsOn[$0] }
        var kinds: [String: ReleaseKind] = [:]
        for album in credited + appearsOn {
            kinds[album.id] = ReleaseKind.of(title: album.title, trackSeconds: album.tracks.map(\.duration))
        }
        self.kinds = kinds
        let key = ArtistNames.key(artist)
        let tracks = credited.flatMap(\.tracks) + appearsOn.flatMap { $0.tracks.filter { ArtistNames.key($0.artist) == key } }
        owned = CleanLibrarySetting.uniquePool(tracks)
        let featured = ArtistDiscography.featured(releases)
        latest = featured.latest.map { credited[$0] }
        favourite = featured.favourite.map { credited[$0] }
    }

    func kind(of album: Album) -> ReleaseKind { kinds[album.id] ?? .album }

    var shelves: [ReleaseShelf] { ReleaseShelf.chips(for: credited.map(kind)) }

    var releaseCount: ArtistReleaseCount {
        ArtistDiscography.count(credited: credited.map(kind), appearsOn: appearsOn.count)
    }

    var totalSeconds: TimeInterval { owned.reduce(0) { $0 + $1.duration } }

    /// Each owned song's listen title key with its length, as `ArtistListening.facts` measures time with.
    var ownedLengths: [(titleKey: String, seconds: Int64)] {
        owned.map { (ListenHistory.titleKey($0.title), Int64($0.duration.rounded())) }
    }

    /// The owned songs the history has no play of, in album order.
    func unheard(_ listening: ArtistListening) -> [Track] {
        listening.unheard(ownedTitleKeys: owned.map { ListenHistory.titleKey($0.title) }).map { owned[$0] }
    }

    /// Last.fm's popular songs narrowed to what the library owns, in Last.fm's order, each song once.
    func popular(_ names: [String]) -> [Track] {
        let preferred = SongVersions.shared.resolve(names: names, owned: owned)
        var byTitle: [String: Track] = [:]
        for track in owned where byTitle[ListenHistory.titleKey(track.title)] == nil {
            byTitle[ListenHistory.titleKey(track.title)] = track
        }
        var seen = Set<URL>()
        return names.compactMap { name in
            guard let track = preferred[name] ?? byTitle[ListenHistory.titleKey(name)], seen.insert(track.fileURL).inserted else { return nil }
            return track
        }
    }

    /// The person's most played songs of the artist that the library owns, with their plays.
    func yourTop(_ listening: ArtistListening) -> [(track: Track, plays: Int)] {
        var byKey: [String: Track] = [:]
        for track in owned where byKey[ListenHistory.titleKey(track.title)] == nil {
            byKey[ListenHistory.titleKey(track.title)] = track
        }
        return listening.songs.compactMap { song in byKey[song.titleKey].map { ($0, song.plays) } }
    }

    static func release(_ album: Album) -> ArtistRelease {
        ArtistRelease(
            title: album.title,
            yearTag: album.year,
            latestAdded: album.tracks.compactMap(\.dbID).max() ?? 0,
            plays: album.tracks.reduce(0) { $0 + max(0, $1.playCount) }
        )
    }
}

/// The artist page's words, shared by iPhone, iPad and the Mac.
/// The Top Songs list: Last.fm's popular songs the library owns, or the person's own most played. Popular wins
/// when it answers within `patience`; after that the list keeps what it shows, so it never reorders under a finger.
nonisolated struct ArtistSongsState: Sendable {
    enum Pick: Sendable, Hashable { case popular, mine }

    static let shown = 5
    static let expandedCount = 10
    static let patience: Duration = .milliseconds(2500)

    var popular: [Track] = []
    var mine: [(track: Track, plays: Int)] = []
    var answered = false
    var pick: Pick = .popular
    var chosen: Pick?
    var expanded = false

    mutating func receive(popular: [Track]) {
        self.popular = popular
        answered = true
        settle()
    }

    mutating func receive(mine: [(track: Track, plays: Int)]) {
        self.mine = mine
        settle()
    }

    /// Popular took too long: show what is known and keep it.
    mutating func stopWaiting() {
        guard !answered else { return }
        answered = true
        settle()
        if !popular.isEmpty || !mine.isEmpty { chosen = pick }
    }

    mutating func choose(_ pick: Pick) {
        self.pick = pick
        chosen = pick
    }

    private mutating func settle() {
        guard answered else { return }
        switch chosen {
        case .mine? where !mine.isEmpty: pick = .mine
        case .popular? where !popular.isEmpty: pick = .popular
        default: pick = popular.isEmpty && !mine.isEmpty ? .mine : .popular
        }
    }

    var showsChips: Bool { !popular.isEmpty && !mine.isEmpty }

    /// Up to `expandedCount` songs with each one's plays from the history, else the song's own count; the artist's
    /// songs in album order when neither Last.fm nor the history knows them.
    func songs(owned: [Track], listening: ArtistListening?) -> [(track: Track, plays: Int)] {
        let plays = Dictionary(listening?.songs.map { ($0.titleKey, $0.plays) } ?? [], uniquingKeysWith: { first, _ in first })
        let source: [Track] = switch pick {
        case .popular where !popular.isEmpty: popular
        case .mine where !mine.isEmpty: mine.map(\.track)
        default: owned
        }
        return source.prefix(Self.expandedCount).map { ($0, plays[ListenHistory.titleKey($0.title)] ?? max(0, $0.playCount)) }
    }

    var title: String {
        if popular.isEmpty && mine.isEmpty { return String(localized: "Songs") }
        if pick == .mine && popular.isEmpty { return String(localized: "Your Top Songs") }
        return String(localized: "Top Songs")
    }

    /// "Show 5 More" or "Show Less" when the list holds more than `shown`.
    func moreTitle(count: Int) -> String? {
        let hidden = count - Self.shown
        guard hidden > 0 else { return nil }
        return expanded ? String(localized: "Show Less") : String(localized: "Show \(hidden) More")
    }
}

nonisolated enum ArtistPageCopy {

    static func plainBio(_ raw: String) -> String? {
        let cut = raw.components(separatedBy: "<a href").first ?? raw
        let text = cut.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    static func kind(_ kind: ArtistKind) -> String {
        switch kind {
        case .person: String(localized: "Solo Artist")
        case .group: String(localized: "artist.kind.band", defaultValue: "Band")
        case .orchestra: String(localized: "Orchestra")
        case .choir: String(localized: "Choir")
        case .character: String(localized: "Character")
        case .other: String(localized: "Artist")
        }
    }

    /// The small capitals over the name: "Band · Aberdeen".
    static func eyebrow(_ profile: ArtistProfile?) -> String? {
        guard let profile else { return nil }
        let place = profile.beginArea ?? profile.area
        return [kind(profile.kind), place].compactMap { $0 }.joinedByDots()
    }

    /// The line under the name: when a band formed and how many play in it, or when a person was born and their age.
    static func lifeLine(_ profile: ArtistProfile?, today: PartialDate = todayDate()) -> String? {
        guard let profile else { return nil }
        switch profile.life(today: today) {
        case let .person(born, died, hasDied, _, age):
            if let born, hasDied, let died { return "\(born.year.asYear())\u{2013}\(died.year.asYear())" }
            guard let born else { return nil }
            let line = String(localized: "Born \(format(born))")
            guard let age, !hasDied else { return line }
            return [line, String(localized: "Age \(age)")].joinedByDots()
        case let .group(formed, disbanded, hasDisbanded, _):
            guard let formed else { return nil }
            if hasDisbanded {
                if let disbanded { return "\(formed.year.asYear())\u{2013}\(disbanded.year.asYear())" }
                return [String(localized: "Formed \(year(formed))"), String(localized: "Disbanded")].joinedByDots()
            }
            let members = profile.currentMemberCount
            let line = String(localized: "Formed \(year(formed))")
            return members > 1 ? [line, String(localized: "\(members) members")].joinedByDots() : line
        }
    }

    /// "3 albums · 42 songs · 2 hr 31 min".
    static func metaLine(_ library: ArtistPageLibrary) -> String {
        var parts: [String] = []
        switch library.releaseCount {
        case .none: break
        case .appearsOn(let count): parts.append(String(localized: "Appears on \(count) albums"))
        case .albums(let count): parts.append(count == 1 ? String(localized: "1 album") : String(localized: "\(count) albums"))
        case .releases(let count): parts.append(count == 1 ? String(localized: "1 release") : String(localized: "\(count) releases"))
        }
        if !library.owned.isEmpty {
            parts.append(songs(library.owned.count))
            parts.append(duration(library.totalSeconds))
        }
        return parts.joinedByDots()
    }

    /// "2 albums · 31 songs" under an artist's tile, or "Appears on 3 albums" for someone with no record of their own.
    static func tileLine(_ library: ArtistPageLibrary) -> String {
        guard !library.credited.isEmpty else { return String(localized: "Appears on \(library.appearsOn.count) albums") }
        return String(localized: "\(library.credited.count) albums \u{00B7} \(library.owned.count) songs")
    }

    static func songs(_ count: Int) -> String {
        count == 1 ? String(localized: "1 song") : String(localized: "\(count) songs")
    }

    static func plays(_ count: Int) -> String {
        count == 1 ? String(localized: "1 play") : String(localized: "\(count) plays")
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        guard minutes >= 60 else { return String(localized: "\(max(1, minutes)) min") }
        return String(localized: "\(minutes / 60) hr \(minutes % 60) min")
    }

    /// "Your #4 artist · 1,203 plays".
    static func standing(_ listening: ArtistListening?) -> String? {
        switch listening?.standing {
        case .mostPlayed(let plays)?: [String(localized: "Your most played artist"), self.plays(plays)].joinedByDots()
        case .ranked(let rank, let plays)?: [String(localized: "Your #\(rank) artist"), self.plays(plays)].joinedByDots()
        case .played(let plays)?: self.plays(plays)
        case nil: nil
        }
    }

    /// "512 hr" from an hour on, minutes below.
    static func listened(_ seconds: Int64) -> String {
        let hours = seconds / 3600
        guard hours >= 1 else { return String(localized: "\(max(1, Int(seconds / 60))) min") }
        return String(localized: "\(Int(hours)) hr")
    }

    /// "First played “Enter Sandman” in March 2008 · Peak year 2016 with 2,140 plays".
    static func story(_ listening: ArtistListening) -> String? {
        var parts: [String] = []
        if let first = listening.first, first.timestamp >= ArtistListening.earliestDated {
            let date = Date(timeIntervalSince1970: TimeInterval(first.timestamp))
            let month = date.formatted(.dateTime.month(.wide).year())
            parts.append(String(localized: "First played \u{201C}\(first.title)\u{201D} in \(month)"))
        }
        if listening.years.count > 1, let peak = listening.peakYear {
            parts.append(String(localized: "Peak year \(peak.year.asYear()) with \(plays(peak.plays))"))
        }
        return parts.isEmpty ? nil : parts.joinedByDots()
    }

    static func releaseKind(_ kind: ReleaseKind) -> String {
        switch kind {
        case .album: String(localized: "Album")
        case .ep: String(localized: "EP")
        case .single: String(localized: "Single")
        case .live: String(localized: "Live")
        case .compilation: String(localized: "Compilation")
        }
    }

    static func shelf(_ shelf: ReleaseShelf) -> String {
        switch shelf {
        case .all: String(localized: "All")
        case .albums: String(localized: "Albums")
        case .singlesAndEPs: String(localized: "Singles & EPs")
        case .live: String(localized: "Live")
        case .compilations: String(localized: "Compilations")
        }
    }

    /// "2016 · Album".
    static func releaseSubtitle(_ album: Album, kind: ReleaseKind) -> String {
        guard let year = ArtistDiscography.year(of: album.year) else { return releaseKind(kind) }
        return [year.asYear(), releaseKind(kind)].joinedByDots()
    }

    static func role(_ key: String) -> String {
        switch key {
        case "vocals": String(localized: "Vocals")
        case "guitar": String(localized: "Guitar")
        case "bass": String(localized: "Bass")
        case "drums": String(localized: "Drums")
        case "keyboards": String(localized: "Keyboards")
        case "synthesizer": String(localized: "Synthesizer")
        case "piano": String(localized: "Piano")
        case "percussion": String(localized: "Percussion")
        case "turntables": String(localized: "Turntables")
        default: key.prefix(1).uppercased() + key.dropFirst()
        }
    }

    /// "Vocals, Guitar".
    static func roles(_ member: ArtistMember, limit: Int = 3) -> String? {
        let words = member.roles.prefix(limit).map(role)
        return words.isEmpty ? nil : ListFormatter.localizedString(byJoining: Array(words))
    }

    /// "1987–1994", "Since 2003".
    static func years(_ member: ArtistMember) -> String? {
        guard let first = member.firstYear else { return nil }
        switch member.status {
        case .current: return String(localized: "Since \(String(first))")
        case .former, .unknown:
            guard let last = member.lastYear else { return String(first) }
            return last == first ? String(first) : "\(first)\u{2013}\(last)"
        }
    }

    static func link(_ kind: ArtistLinkKind) -> String {
        switch kind {
        case .official: String(localized: "Official Website")
        case .bandcamp: "Bandcamp"
        case .soundcloud: "SoundCloud"
        case .youtube: "YouTube"
        case .instagram: "Instagram"
        case .x: "X"
        case .tiktok: "TikTok"
        case .facebook: "Facebook"
        case .bluesky: "Bluesky"
        case .discogs: "Discogs"
        }
    }

    static func linkSymbol(_ kind: ArtistLinkKind) -> String {
        switch kind {
        case .official: "globe"
        case .bandcamp, .soundcloud: "waveform"
        case .youtube: "play.rectangle"
        case .instagram: "camera"
        case .x, .bluesky, .facebook: "bubble.left"
        case .tiktok: "music.note"
        case .discogs: "opticaldisc"
        }
    }

    /// One labelled fact of the About section.
    struct Fact: Hashable, Sendable {
        let label: String
        let value: String
    }

    /// Born or formed, died or disbanded, where, the genres and Last.fm's reach: only what is known.
    static func facts(profile: ArtistProfile?, genres: [String], reach: (listeners: Int, plays: Int)?, today: PartialDate = todayDate()) -> [Fact] {
        var facts: [Fact] = []
        if let profile {
            switch profile.life(today: today) {
            case let .person(born, died, hasDied, birthplace, age):
                if let born {
                    let value = !hasDied && age != nil ? format(born) + " (" + String(localized: "Age \(age ?? 0)") + ")" : format(born)
                    facts.append(Fact(label: String(localized: "Born"), value: value))
                }
                if hasDied, let died {
                    let value = age.map { format(died) + " (" + String(localized: "Age \($0)") + ")" } ?? format(died)
                    facts.append(Fact(label: String(localized: "Died"), value: value))
                }
                if let birthplace { facts.append(Fact(label: String(localized: "Birthplace"), value: birthplace)) }
            case let .group(formed, disbanded, hasDisbanded, origin):
                if let formed { facts.append(Fact(label: String(localized: "Formed"), value: format(formed))) }
                if hasDisbanded {
                    facts.append(Fact(label: String(localized: "Disbanded"), value: disbanded.map(format) ?? "\u{2014}"))
                }
                if let origin { facts.append(Fact(label: String(localized: "Origin"), value: origin)) }
            }
        }
        if !genres.isEmpty {
            facts.append(Fact(label: String(localized: "Genres"), value: ListFormatter.localizedString(byJoining: genres)))
        }
        if let reach, reach.listeners > 0 {
            let listeners = reach.listeners.formatted(.number.notation(.compactName))
            let plays = reach.plays.formatted(.number.notation(.compactName))
            facts.append(Fact(label: "Last.fm", value: String(localized: "\(listeners) listeners \u{00B7} \(plays) plays")))
        }
        return facts
    }

    static func format(_ date: PartialDate) -> String {
        var components = DateComponents()
        components.year = date.year
        components.month = date.month ?? 1
        components.day = date.day ?? 1
        guard let day = Calendar(identifier: .gregorian).date(from: components) else { return date.year.asYear() }
        if date.day != nil, date.month != nil { return day.formatted(date: .long, time: .omitted) }
        if date.month != nil { return day.formatted(.dateTime.month(.wide).year()) }
        return day.formatted(.dateTime.year())
    }

    /// The year alone, written as the language writes one: "1994", in Japanese "1994年".
    static func year(_ date: PartialDate) -> String {
        format(PartialDate(year: date.year))
    }

    static func todayDate(_ now: Date = Date()) -> PartialDate {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
        return PartialDate(year: parts.year ?? 1970, month: parts.month, day: parts.day)
    }

    /// The members rail and, for a band still going, the former members rail; for a person, the bands they are in.
    static func memberRails(_ profile: ArtistProfile?) -> [(title: String, members: [ArtistMember])] {
        guard let profile else { return [] }
        if profile.kind.isPersonLike {
            return profile.memberOf.isEmpty ? [] : [(String(localized: "Member Of"), profile.memberOf)]
        }
        if profile.ended {
            return profile.members.isEmpty ? [] : [(String(localized: "Members"), profile.members)]
        }
        let current = profile.members.filter { $0.status != .former }
        let former = profile.members.filter { $0.status == .former }
        var rails: [(title: String, members: [ArtistMember])] = []
        if !current.isEmpty { rails.append((String(localized: "Members"), current)) }
        if !former.isEmpty { rails.append((String(localized: "Former Members"), former)) }
        return rails
    }

    static func sources(profile: Bool, story: Bool, lastFM: Bool, portraits: Bool = false) -> String? {
        var parts: [String] = []
        if profile { parts.append(String(localized: "Details from MusicBrainz")) }
        if story { parts.append(String(localized: "Story from Wikipedia")) }
        if portraits { parts.append(String(localized: "Member photos from Wikimedia Commons")) }
        if lastFM { parts.append(String(localized: "Listeners from Last.fm")) }
        return parts.isEmpty ? nil : parts.joinedByDots()
    }

    static func musicBrainzURL(_ mbid: String) -> URL? {
        URL(string: "https://musicbrainz.org/artist/\(mbid)")
    }
}
