import Foundation
import MidgarCore
import FlaccyCore
import FlaccyEngine

/// Everything Home shows, gathered once off the main actor and rendered by
/// the iPhone's `HomeViewController` and the Mac's `MacHomeViewController`.
nonisolated struct HomeFeed: Sendable {

    nonisolated struct Resume: Sendable {
        let context: PlaybackContext
        let point: ResumePoint
        let currentTrack: Track
        let album: Album?
    }

    nonisolated struct UpNext: Sendable {
        let mix: SuggestedPlaylist
        let albums: [Album]
    }

    nonisolated struct DayOne: Sendable {
        let songs: Int
        let albums: Int
        let hiRes: Int
        let coverAlbums: [Album]
    }

    /// One thing to go back to: an album, a playlist, a mix or a radio,
    /// with up to four albums for its cover.
    nonisolated struct Item: Sendable, Hashable {
        let context: PlaybackContext
        let coverAlbums: [Album]
        let trackCount: Int

        static func == (lhs: Item, rhs: Item) -> Bool { lhs.context == rhs.context }
        func hash(into hasher: inout Hasher) { hasher.combine(context) }
    }

    nonisolated struct Memory: Sendable {
        let pick: OnThisDayPick
        let album: Album
    }

    /// The album Discover picked for today, and where it stands with the person.
    nonisolated struct TodaysAlbum: Sendable, Hashable {
        let leaf: Discover.Leaf
        let place: Discover.Place
    }

    let facts: HomeAvailability
    let hero: HomeHero
    let blocks: [HomeBlock]
    let resume: Resume?
    let upNext: UpNext?
    let dayOne: DayOne?
    let jumpBackIn: [Item]
    let mixes: [SuggestedPlaylist]
    let recentlyAdded: [Album]
    let onThisDay: Memory?
    let week: WeekGlance?
    var todaysAlbum: TodaysAlbum? = nil
    var promo: HomePromo? = nil
    var proofLines: [PaywallProof.Line] = []

    static let empty = HomeFeed(
        facts: HomeAvailability(
            libraryTrackCount: 0, hasListeningHistory: false, isPlaying: false, canResume: false,
            jumpBackInCount: 0, recentlyAddedCount: 0, hasOnThisDay: false, hasWeekPlays: false
        ),
        hero: .empty, blocks: [], resume: nil, upNext: nil, dayOne: nil, jumpBackIn: [], mixes: [],
        recentlyAdded: [], onThisDay: nil, week: nil
    )

    /// What leads the page, in words for the log: the hero and the one thing
    /// it offers, so a lead that moves after the first frame shows up there.
    var leadDescription: String {
        if let promo, promo.placement == .replacesHero { return "promo \(promo)" }
        switch hero {
        case .resume: return "resume \(resume?.context.key ?? "")"
        case .upNext: return "upNext \(upNext?.mix.id ?? "") \(upNext?.mix.title ?? "")"
        case .dayOne: return "dayOne"
        case .empty: return "empty"
        }
    }

    /// This feed with the promo card and the proof lines behind it.
    func with(promo: HomePromo?, proofLines: [PaywallProof.Line]) -> HomeFeed {
        var copy = self
        copy.promo = promo
        copy.proofLines = proofLines
        return copy
    }
}

/// Logs what leads Home when it first opens and each time it moves after.
nonisolated struct HomeLeadLog {

    private var shown: String?

    mutating func note(_ feed: HomeFeed) {
        let lead = feed.leadDescription
        guard lead != shown else { return }
        MidgarLog.info(shown == nil ? "Home opens on \(lead)" : "Home lead moved to \(lead)", category: .ui)
        shown = lead
    }
}

/// What Home needs from the entitlement and the library to decide its one
/// promo card, frozen on the main actor beside the rest of the inputs.
nonisolated struct HomePromoInputs: Sendable {
    let phase: HomePromo.Phase
    let entitlementsLoaded: Bool
    let welcomeBackOpen: Bool
    let playsAreScrobbled: Bool
    let ownTrackCount: Int

    @MainActor
    static func current(tracks: [Track], manager: PurchaseManager = .shared) -> HomePromoInputs {
        let sampleNames = SampleMusicService.sampleFileNames
        let own = tracks.lazy.filter { !SampleMusicService.isSample($0.fileURL, among: sampleNames) }.count
        var welcomeBackOpen = false
        if case .available = manager.lapsedOfferState, manager.lapsedLifetimeOffer != nil { welcomeBackOpen = true }
        return HomePromoInputs(
            phase: HomePromo.Phase(manager.state),
            entitlementsLoaded: manager.hasLoadedEntitlements,
            welcomeBackOpen: welcomeBackOpen,
            playsAreScrobbled: LastFMService.shared.isAuthenticated,
            ownTrackCount: own
        )
    }
}

/// What the main actor hands the builder: the library, the player and the
/// person's own Home state, frozen at one moment.
nonisolated struct HomeFeedInputs: Sendable {
    let albums: [Album]
    let tracks: [Track]
    let roster: ArtistRoster
    let isPlaying: Bool
    let queue: [Track]
    let currentIndex: Int
    let context: PlaybackContext
    let resumePoint: ResumePoint?
    let recents: [RecentContexts.Entry]
    let dismissed: [String: Date]
    let layout: HomeLayout
    let promo: HomePromoInputs
    let now: Date
    let calendar: Calendar
    var todaysLeaf: Discover.Leaf? = nil

    @MainActor
    static func current(player: AudioPlaying = AudioPlayer.shared, library: LibraryProviding = Library.shared) -> HomeFeedInputs {
        HomeFeedInputs(
            albums: library.albums,
            tracks: library.allTracks,
            roster: library.artistRoster,
            isPlaying: player.isPlaying,
            queue: player.queue,
            currentIndex: player.currentIndex,
            context: player.playbackContext,
            resumePoint: player.resumePoint,
            recents: RecentContextStore.shared.recents.entries,
            dismissed: RecentContextStore.shared.recents.dismissed,
            layout: HomeLayoutStore.shared.layout,
            promo: HomePromoInputs.current(tracks: library.allTracks),
            now: Date(),
            calendar: .listening,
            todaysLeaf: HomeLayoutStore.shared.layout.isVisible(.todaysAlbum) ? DiscoverStore.shared.leaf : nil
        )
    }
}

/// Times the stages of one Home build, for the first frame's log line.
nonisolated struct HomeBuildClock: Sendable {

    private var mark = DispatchTime.now().uptimeNanoseconds
    private(set) var stages: [String] = []

    mutating func lap(_ stage: String) {
        let now = DispatchTime.now().uptimeNanoseconds
        stages.append("\(stage) \((now - mark) / 1_000_000)")
        mark = now
    }

    var summary: String {
        stages.joined(separator: ", ")
    }
}

/// Builds a `HomeFeed`. Pure apart from the database reads, and cheap on a
/// large history: the scrobble table is read by date ranges, never whole,
/// except where the existing suggestions already read it.
nonisolated enum HomeFeedBuilder {

    nonisolated static func build(_ inputs: HomeFeedInputs, database: DatabaseManager = .shared) -> HomeFeed {
        var clock = HomeBuildClock()
        return build(inputs, database: database, history: nil, clock: &clock)
    }

    /// Builds from `history` when it was read moments ago (the launch
    /// prefetch), else reads it first.
    nonisolated static func build(
        _ inputs: HomeFeedInputs,
        database: DatabaseManager = .shared,
        history prefetched: HomeHistoryRows?,
        clock: inout HomeBuildClock
    ) -> HomeFeed {
        let promo = promoCard(inputs.promo, database: database)
        clock.lap("promo")
        guard !inputs.tracks.isEmpty else { return HomeFeed.empty.with(promo: promo.card, proofLines: promo.proof) }
        let history = prefetched ?? readHistory(now: inputs.now, calendar: inputs.calendar, database: database)
        clock.lap(prefetched == nil ? "history" : "prefetched")
        let index = AlbumIndex(albums: inputs.albums)
        let names = ContextNames(index: index, roster: inputs.roster)
        let hasHistory = history.hasLivePlays

        let resume = resumeCard(inputs, names: names)
        let canResume = resume.map { $0.point.isResumable(now: inputs.now) } ?? false
        let mixes = hasHistory
            ? SuggestedPlaylistService.build(
                pool: CleanLibrarySetting.uniquePool(inputs.tracks), albums: inputs.albums, tallies: history.tallies, now: inputs.now
            )
            : []
        clock.lap("mixes")

        let playingKey = inputs.queue.isEmpty ? nil : names.current(inputs.context).key
        let historyEntries = historyAlbums(history.recentAlbums, index: index)
        let items = jumpBackIn(inputs, history: historyEntries, excluding: Set([playingKey].compactMap { $0 }), names: names, mixes: mixes, database: database)
        clock.lap("jump")

        let recentlyAdded = recentlyAddedAlbums(inputs, dateAdded: history.dateAddedByPath)
        let memory = onThisDay(inputs, rows: history.onThisDay, index: index)
        let week = WeekGlance.compute(homePlays(history.week), now: inputs.now, calendar: inputs.calendar)
        clock.lap("added+memory+week")

        let facts = HomeAvailability(
            libraryTrackCount: inputs.tracks.count,
            hasListeningHistory: hasHistory,
            isPlaying: inputs.isPlaying,
            canResume: canResume,
            jumpBackInCount: items.count,
            recentlyAddedCount: recentlyAdded.count,
            hasOnThisDay: memory != nil,
            hasWeekPlays: week.hasPlays
        )
        let composed = HomeComposer.hero(for: facts)
        let upNext = composed == .upNext ? upNextCard(mixes: mixes, index: index) : nil
        let hero = heroToShow(composed, hasUpNext: upNext != nil)
        let dayOne = hero == .dayOne ? dayOneCard(inputs, recentlyAdded: recentlyAdded) : nil

        return HomeFeed(
            facts: facts,
            hero: hero,
            blocks: HomeComposer.blocks(layout: inputs.layout, facts: facts),
            resume: hero == .resume ? resume : nil,
            upNext: upNext,
            dayOne: dayOne,
            jumpBackIn: items,
            mixes: mixes,
            recentlyAdded: recentlyAdded,
            onThisDay: memory,
            week: week.hasPlays ? week : nil,
            todaysAlbum: inputs.todaysLeaf.map { todaysAlbum($0, index: index, database: database) },
            promo: promo.card,
            proofLines: promo.proof
        )
    }

    /// Everything Home reads from the history for a build at `now`, in one read.
    nonisolated static func readHistory(now: Date, calendar: Calendar, database: DatabaseManager = .shared) -> HomeHistoryRows {
        (try? database.homeHistory(historyRequest(now: now, calendar: calendar))) ?? .nothing(at: now)
    }

    nonisolated static func historyRequest(now: Date, calendar: Calendar) -> HomeHistoryRequest {
        HomeHistoryRequest(
            now: now,
            tallyWindows: SuggestedPlaylistService.tallyWindows(now: now),
            recentAlbumLimit: 60,
            datedSince: HomePlay.earliestDated,
            onThisDaySpans: onThisDaySpans(now: now, calendar: calendar),
            weekSpan: DateInterval(start: now.addingTimeInterval(-2 * WeekGlance.window), end: now.addingTimeInterval(1))
        )
    }

    /// Up Next leads with a mix, and a library with only a little history has
    /// none to lead with yet. Home then shows what a new library shows, as the
    /// Linux client does, and never a hero with nothing in it.
    nonisolated static func heroToShow(_ hero: HomeHero, hasUpNext: Bool) -> HomeHero {
        hero == .upNext && !hasUpNext ? .dayOne : hero
    }

    /// The one card Home spends on getting music in or on Flaccy Pro, through
    /// the shared `HomePromo` rule. The paywall's proof is only read for the
    /// phases that can show it, so a paid or brand-new library costs nothing.
    nonisolated private static func promoCard(
        _ inputs: HomePromoInputs, database: DatabaseManager
    ) -> (card: HomePromo?, proof: [PaywallProof.Line]) {
        var proof: [PaywallProof.Line] = []
        if inputs.ownTrackCount > 0, inputs.phase.hasProof {
            let snapshot = PurchaseManager.proofSnapshot(playsAreScrobbled: inputs.playsAreScrobbled, database: database)
            if snapshot.hasLibrary { proof = snapshot.lines(modelsAvailable: FlaccyModelRegion.modelsAvailable) }
        }
        let card = HomePromo.card(for: HomePromo.Facts(
            phase: inputs.phase,
            entitlementsLoaded: inputs.entitlementsLoaded,
            ownTrackCount: inputs.ownTrackCount,
            welcomeBackOpen: inputs.welcomeBackOpen,
            proofLineCount: proof.count
        ))
        return (card, proof)
    }

    /// Library albums looked up by Home's album key, with a fallback on the
    /// title alone when exactly one album carries it (a history row names the
    /// performing artist, a compilation is filed under its credit).
    nonisolated struct AlbumIndex: Sendable {
        let byKey: [String: Album]
        let byTitle: [String: [Album]]

        init(albums: [Album]) {
            var byKey: [String: Album] = [:]
            var byTitle: [String: [Album]] = [:]
            for album in albums {
                byKey[HomeKeys.album(title: album.title, credit: album.artist)] = album
                byTitle[HomeKeys.fold(album.title), default: []].append(album)
            }
            self.byKey = byKey
            self.byTitle = byTitle
        }

        func album(title: String, artist: String) -> Album? {
            if let exact = byKey[HomeKeys.album(title: title, credit: artist)] { return exact }
            let foldedTitle = HomeKeys.fold(LibraryHygiene.releaseTitle(title))
            let candidates = byTitle[foldedTitle] ?? []
            if candidates.count == 1 { return candidates[0] }
            return AlbumLookup.album(titled: title, by: [artist], in: candidates)
        }

        func album(forKey key: String) -> Album? {
            if let exact = byKey[key] { return exact }
            guard let separator = key.range(of: HomeKeys.separator) else { return nil }
            let title = HomeKeys.fold(LibraryHygiene.releaseTitle(String(key[..<separator.lowerBound])))
            return AlbumLookup.album(filedUnder: key, in: byTitle[title] ?? [])
        }
    }

    /// What the person started, as the library names it today. Albums and artist radios were saved under the lead of their
    /// artist alone ("Bookends" by "Simon") while the library showed them so, and are one thing with what it shows now.
    nonisolated struct ContextNames: Sendable {
        let index: AlbumIndex
        let roster: ArtistRoster

        func current(_ context: PlaybackContext) -> PlaybackContext {
            switch context.kind {
            case .album:
                return index.album(forKey: context.id).map(HomeFeedBuilder.albumContext) ?? context
            case .radio:
                guard let artist = AudioPlayer.radioArtist(ofContext: context.id),
                      let name = roster.listedName(for: artist) else { return context }
                return AudioPlayer.artistRadioContext(name)
            case .playlist, .mix, .queue:
                return context
            }
        }

        func current(_ entries: [RecentContexts.Entry]) -> [RecentContexts.Entry] {
            entries.map { RecentContexts.Entry(context: current($0.context), playedAt: $0.playedAt) }
        }

        /// What was taken off Jump Back In, each under the key it has today and the last time it was taken off.
        func current(dismissed: [String: Date]) -> [String: Date] {
            Dictionary(dismissed.map { (currentKey($0.key), $0.value) }, uniquingKeysWith: max)
        }

        private func currentKey(_ key: String) -> String {
            let parts = key.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2, let kind = PlaybackContext.Kind(rawValue: parts[0]) else { return key }
            return current(PlaybackContext(kind: kind, id: parts[1], title: "", subtitle: "")).key
        }
    }

    nonisolated private static func resumeCard(_ inputs: HomeFeedInputs, names: ContextNames) -> HomeFeed.Resume? {
        guard let point = inputs.resumePoint, inputs.queue.indices.contains(inputs.currentIndex) else { return nil }
        let track = inputs.queue[inputs.currentIndex]
        return HomeFeed.Resume(
            context: names.current(inputs.context),
            point: point,
            currentTrack: track,
            album: names.index.album(title: track.albumTitle, artist: track.credit)
        )
    }

    nonisolated private static func historyAlbums(
        _ rows: [(albumTitle: String, artist: String, lastPlayed: Date)], index: AlbumIndex
    ) -> [RecentContexts.Entry] {
        rows
            .compactMap { row in
                guard let album = index.album(title: row.albumTitle, artist: row.artist) else { return nil }
                return RecentContexts.Entry(context: albumContext(album), playedAt: row.lastPlayed)
            }
    }

    nonisolated static func albumContext(_ album: Album) -> PlaybackContext {
        PlaybackContext(
            kind: .album,
            id: HomeKeys.album(title: album.title, credit: album.artist),
            title: album.title,
            subtitle: album.artist
        )
    }

    nonisolated private static func jumpBackIn(
        _ inputs: HomeFeedInputs,
        history: [RecentContexts.Entry],
        excluding: Set<String>,
        names: ContextNames,
        mixes: [SuggestedPlaylist],
        database: DatabaseManager
    ) -> [HomeFeed.Item] {
        let picked = JumpBackIn.pick(
            recents: names.current(inputs.recents), history: history, excluding: excluding,
            dismissed: names.current(dismissed: inputs.dismissed), limit: 24
        )
        var items: [HomeFeed.Item] = []
        for context in picked where items.count < HomeComposer.jumpBackInLimit {
            if let item = item(for: context, index: names.index, mixes: mixes, inputs: inputs, database: database) {
                items.append(item)
            }
        }
        return items
    }

    /// Resolves a context to something playable now, or nil when it no longer
    /// exists (an album that was removed, a mix that did not qualify today).
    nonisolated static func item(
        for context: PlaybackContext,
        index: AlbumIndex,
        mixes: [SuggestedPlaylist],
        inputs: HomeFeedInputs,
        database: DatabaseManager
    ) -> HomeFeed.Item? {
        switch context.kind {
        case .album:
            guard let album = index.album(forKey: context.id) else { return nil }
            return HomeFeed.Item(context: context, coverAlbums: [album], trackCount: album.tracks.count)
        case .playlist:
            guard let id = Int64(context.id) else { return nil }
            let tracks = playlistTracks(id: id, library: inputs.tracks, database: database)
            guard !tracks.isEmpty else { return nil }
            return HomeFeed.Item(context: context, coverAlbums: coverAlbums(tracks, index: index), trackCount: tracks.count)
        case .mix:
            guard let mix = mixes.first(where: { $0.id == context.id }) else { return nil }
            let refreshed = PlaybackContext(kind: .mix, id: mix.id, title: mix.title, subtitle: mix.subtitle)
            return HomeFeed.Item(context: refreshed, coverAlbums: coverAlbums(mix.tracks, index: index), trackCount: mix.tracks.count)
        case .radio:
            let seeds = radioSeedAlbums(context, inputs: inputs, index: index)
            return HomeFeed.Item(context: context, coverAlbums: seeds, trackCount: 0)
        case .queue:
            return nil
        }
    }

    nonisolated static func playlistTracks(id: Int64, library: [Track], database: DatabaseManager) -> [Track] {
        let records = (try? database.fetchPlaylistTracks(playlistId: id)) ?? []
        guard !records.isEmpty else { return [] }
        let byPath = Dictionary(library.map { ($0.fileURL.standardizedFileURL.path, $0) }, uniquingKeysWith: { first, _ in first })
        let root = LibraryPaths.root
        return records.compactMap { byPath[root.appendingPathComponent($0.trackFileURL).standardizedFileURL.path] }
    }

    /// The first four distinct albums of `tracks`, in order, for a mosaic.
    nonisolated static func coverAlbums(_ tracks: [Track], index: AlbumIndex) -> [Album] {
        var seen = Set<String>()
        var albums: [Album] = []
        for track in tracks where albums.count < 4 {
            guard let album = index.album(title: track.albumTitle, artist: track.credit),
                  seen.insert(album.id).inserted else { continue }
            albums.append(album)
        }
        return albums
    }

    nonisolated private static func radioSeedAlbums(_ context: PlaybackContext, inputs: HomeFeedInputs, index: AlbumIndex) -> [Album] {
        if let artist = AudioPlayer.radioArtist(ofContext: context.id) {
            let key = ArtistNames.key(artist)
            let tracks = inputs.tracks.filter { ArtistNames.key($0.artist) == key || ArtistNames.key($0.credit) == key }
            return coverAlbums(tracks, index: index)
        }
        return Array(inputs.albums.prefix(4))
    }

    nonisolated private static func upNextCard(mixes: [SuggestedPlaylist], index: AlbumIndex) -> HomeFeed.UpNext? {
        guard let id = HomeComposer.heroMix(among: mixes.map(\.id)),
              let mix = mixes.first(where: { $0.id == id }) else { return nil }
        return HomeFeed.UpNext(mix: mix, albums: coverAlbums(mix.tracks, index: index))
    }

    nonisolated private static func dayOneCard(_ inputs: HomeFeedInputs, recentlyAdded: [Album]) -> HomeFeed.DayOne {
        let hiRes = inputs.albums.filter { album in
            album.tracks.contains { $0.isLossless && (($0.bitDepth ?? 0) > 16 || ($0.sampleRate ?? 0) > 48_000) }
        }.count
        return HomeFeed.DayOne(
            songs: inputs.tracks.count,
            albums: inputs.albums.count,
            hiRes: hiRes,
            coverAlbums: Array(recentlyAdded.prefix(4))
        )
    }

    /// Newest first by the newest track each album holds, through the same
    /// rule the Recently Added chip uses, capped for Home. A song's path is
    /// read through `LibraryPaths`, so an album on a server (whose track URL
    /// is not a file under the library folder) finds its own date added.
    nonisolated private static func recentlyAddedAlbums(_ inputs: HomeFeedInputs, dateAdded added: [String: Date]) -> [Album] {
        let entries: [(id: String, dateAdded: Date)] = inputs.albums.map { album in
            let newest = album.tracks.compactMap { track -> Date? in
                added[LibraryPaths.relativePath(of: track.fileURL)]
            }.max() ?? .distantPast
            return (id: album.id, dateAdded: newest)
        }
        let ids = LibraryFilterRules.recentlyAdded(entries, now: inputs.now, thresholds: .albums)
        let byID = Dictionary(inputs.albums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.prefix(HomeComposer.recentlyAddedLimit).compactMap { byID[$0] }
    }

    /// The spans On This Day reads: this calendar day in each earlier year
    /// with dated plays, and the week around this day a year ago.
    nonisolated static func onThisDaySpans(now: Date, calendar: Calendar) -> [DateInterval] {
        var spans: [DateInterval] = []
        let today = calendar.dateComponents([.year, .month, .day], from: now)
        guard let thisYear = today.year else { return [] }
        let firstYear = calendar.component(.year, from: HomePlay.earliestDated)
        if firstYear < thisYear {
            for year in firstYear..<thisYear {
                var parts = today
                parts.year = year
                guard let start = calendar.date(from: parts),
                      calendar.component(.day, from: start) == today.day,
                      let end = calendar.date(byAdding: .day, value: 1, to: start) else { continue }
                spans.append(DateInterval(start: start, end: end))
            }
        }
        if let yearAgo = calendar.date(byAdding: .year, value: -1, to: now) {
            let anchor = calendar.startOfDay(for: yearAgo)
            if let start = calendar.date(byAdding: .day, value: -OnThisDay.weekSpanDays, to: anchor),
               let end = calendar.date(byAdding: .day, value: OnThisDay.weekSpanDays + 1, to: anchor) {
                spans.append(DateInterval(start: start, end: end))
            }
        }
        return spans
    }

    nonisolated private static func onThisDay(_ inputs: HomeFeedInputs, rows: [ScrobbleRecord], index: AlbumIndex) -> HomeFeed.Memory? {
        var seen = Set<Int64>()
        let plays = rows.compactMap { row -> HomePlay? in
            if let id = row.id, !seen.insert(id).inserted { return nil }
            return HomePlay(album: row.albumTitle, artist: row.artist, at: row.timestamp, seconds: row.duration)
        }
        guard let pick = OnThisDay.pick(plays, now: inputs.now, calendar: inputs.calendar),
              let album = index.album(title: pick.album, artist: pick.artist) else { return nil }
        return HomeFeed.Memory(pick: pick, album: album)
    }

    /// Where the day's album stands is known by its name alone: Home has no catalogue in hand.
    nonisolated private static func todaysAlbum(_ leaf: Discover.Leaf, index: AlbumIndex, database: DatabaseManager) -> HomeFeed.TodaysAlbum {
        guard index.byKey[HomeKeys.album(title: leaf.title, credit: leaf.credit)] == nil else { return HomeFeed.TodaysAlbum(leaf: leaf, place: .owned) }
        let key = WantlistService.normKey(kind: .album, title: leaf.title, artist: leaf.credit)
        if (try? database.fetchHeldAlbums())?.contains(where: { $0.normKey == key }) == true { return HomeFeed.TodaysAlbum(leaf: leaf, place: .held) }
        let wanted = (try? database.fetchWantlist(states: [WantlistState.wanted.rawValue])) ?? []
        return HomeFeed.TodaysAlbum(leaf: leaf, place: wanted.contains { $0.normKey == key } ? .wanted : .none)
    }

    nonisolated private static func homePlays(_ rows: [ScrobbleRecord]) -> [HomePlay] {
        rows.map { HomePlay(album: $0.albumTitle, artist: $0.artist, at: $0.timestamp, seconds: $0.duration) }
    }
}
