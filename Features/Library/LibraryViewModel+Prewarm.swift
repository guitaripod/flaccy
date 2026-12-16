import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Works the next tab's data out off the main thread as soon as the library changes, so the first
/// visit to Songs, Artists, Genres or Playlists applies a snapshot built from warm values instead
/// of sorting, folding, grouping and reading the database under the tap.
extension LibraryViewModel {

    private nonisolated struct IndexWarm: Sendable {
        let key: IndexKey
        let titles: [String]
    }

    private nonisolated struct SongsWarmResult: Sendable {
        let sorted: [Track]
        let counts: [String: Int]
        let clean: CleanSongsCache?
        let index: IndexWarm?
    }

    private nonisolated struct ArtistsWarmResult: Sendable {
        let sorted: [ArtistItem]
        let firstAlbums: [String: Album]
        let index: IndexWarm
    }

    private nonisolated struct PlaylistsWarmResult: Sendable {
        let playlists: [PlaylistItem]
        let folders: [PlaylistFolderRecord]
        let suggestions: [SuggestedPlaylist]
    }

    private nonisolated struct AlbumsWarmResult: Sendable {
        let representatives: [String: Track]
        let recent: [Album]
    }

    /// Starts one background pass per segment. A pass from an older library generation or one
    /// that a sort or playlist edit superseded is ignored when it lands.
    func startPrewarming() {
        guard !library.albums.isEmpty else { return }
        for segment in [Segment.albums, .songs, .artists, .genres, .playlists] {
            launchWarm(segment)
        }
    }

    func restartWarm(for segment: Segment) {
        resetWarm(segment)
        guard !library.albums.isEmpty else { return }
        launchWarm(segment)
    }

    func waitForPrewarming() async {
        for task in segmentWarmTasks.values {
            await task.value
        }
    }

    func ensureWarm(_ segment: Segment) async {
        if segmentWarmTasks[segment] == nil {
            guard !library.albums.isEmpty else { return }
            launchWarm(segment)
        }
        await segmentWarmTasks[segment]?.value
    }

    func resetRecentAlbumsWarm() {
        resetWarm(.albums)
    }

    private func launchWarm(_ segment: Segment) {
        guard segmentWarmTasks[segment] == nil else { return }
        let generation = prewarmGeneration
        warmTokens[segment, default: 0] += 1
        let token = warmTokens[segment] ?? 0
        if segment == .songs { scrobbleCountsWarming = true }
        segmentWarmTasks[segment] = Task { [weak self] in
            guard let self else { return }
            await self.warm(segment, generation: generation, token: token)
        }
    }

    private func resetWarm(_ segment: Segment) {
        warmTokens[segment, default: 0] += 1
        segmentWarmTasks.removeValue(forKey: segment)?.cancel()
        if segment == .songs { scrobbleCountsWarming = false }
    }

    private func isCurrentWarm(_ segment: Segment, generation: Int, token: Int) -> Bool {
        generation == prewarmGeneration && warmTokens[segment] == token
    }

    private func warm(_ segment: Segment, generation: Int, token: Int) async {
        await warmTrackMeta()
        guard isCurrentWarm(segment, generation: generation, token: token) else { return }
        switch segment {
        case .albums:
            await warmAlbums(generation: generation, token: token)
        case .songs:
            await warmSongs(generation: generation, token: token)
        case .artists:
            await warmArtists(generation: generation, token: token)
        case .genres:
            await warmGenres(generation: generation, token: token)
        case .playlists:
            await warmPlaylists(generation: generation, token: token)
        }
    }

    private func warmAlbums(generation: Int, token: Int) async {
        let albums = library.albums
        let meta = trackMeta
        let result = await Task.detached(priority: .utility) { () -> AlbumsWarmResult in
            var map = [String: Track]()
            map.reserveCapacity(albums.count)
            for album in albums {
                if let track = LibraryViewModel.representativeTrack(in: album, meta: meta) {
                    map[LibraryViewModel.representativeTrackKey(for: album)] = track
                }
            }
            let pairs = (try? DatabaseManager.shared.fetchRecentlyPlayedAlbums(limit: 6)) ?? []
            let recent = pairs.compactMap { pair in
                albums.first { $0.title == pair.albumTitle && $0.artist == pair.artist }
            }
            return AlbumsWarmResult(representatives: map, recent: recent)
        }.value
        guard isCurrentWarm(.albums, generation: generation, token: token) else { return }
        cacheLock.withLock {
            for (key, track) in result.representatives where cachedRepresentativeTracks[key] == nil {
                cachedRepresentativeTracks[key] = track
            }
            cachedRecentAlbums = result.recent
        }
    }

    private func warmSongs(generation: Int, token: Int) async {
        let tracks = library.allTracks
        guard !tracks.isEmpty else {
            guard isCurrentWarm(.songs, generation: generation, token: token) else { return }
            cachedSortedSongs = []
            scrobbleCountsWarming = false
            return
        }
        let sort = songSort
        let range = scrobbleRange
        let cleanEnabled = CleanLibrarySetting.isEnabled
        let usesClean = cleanEnabled && filter == .all && source == nil
        let key = currentIndexKey(segment: .songs)
        let canIndex = filter == .all && source == nil && searchQuery.isEmpty
        if CleanLibrarySetting.isEnabled {
            await SongVersions.shared.waitUntilBuilt()
            guard isCurrentWarm(.songs, generation: generation, token: token) else { return }
        }
        let meta = trackMeta
        let result = await Task.detached(priority: .utility) { () -> SongsWarmResult in
            let counts = LastFMStatsService.shared.scrobbleCounts(period: range)
            let sorted = LibraryViewModel.sortedSongs(tracks, sort: sort, meta: meta, scrobbleCounts: counts)
            var clean: CleanSongsCache?
            if usesClean {
                let versions = SongVersions.shared.onePerWorkWithCopies(sorted)
                let collapsed = LibraryHygiene.collapsingDuplicateSongs(versions.tracks) { track in
                    let loved = LovedTracksService.shared.isLoved(track: track) ? 2 : 0
                    let played = meta[LibraryPaths.relativePath(of: track.fileURL)]?.lastPlayed != nil ? 1 : 0
                    return loved + played
                }
                var copies = collapsed.copies
                for (key, value) in versions.copies {
                    copies[key, default: []] += value
                }
                clean = CleanSongsCache(source: sorted, tracks: collapsed.tracks, copies: copies)
            }
            var index: IndexWarm?
            if canIndex {
                let names = (clean?.tracks ?? sorted).map { sort == .artist ? $0.artist : $0.title }
                index = IndexWarm(key: key, titles: LibraryViewModel.indexTitles(for: names))
            }
            return SongsWarmResult(sorted: sorted, counts: counts, clean: clean, index: index)
        }.value
        guard isCurrentWarm(.songs, generation: generation, token: token) else { return }
        cacheLock.withLock {
            cachedScrobbleCounts = (range, result.counts)
            cachedSortedSongs = result.sorted
            if let clean = result.clean { cachedCleanSongs = clean }
            if let index = result.index, index.key == key { cachedIndexTitles[.songs] = (index.key, index.titles) }
        }
        scrobbleCountsWarming = false
    }

    private func warmArtists(generation: Int, token: Int) async {
        let albums = library.albums
        let meta = trackMeta
        let sort = artistSort
        let period = scrobbleRange
        let key = currentIndexKey(segment: .artists)
        let canIndex = searchQuery.isEmpty
        let result = await Task.detached(priority: .utility) { () -> ArtistsWarmResult in
            let items = LibraryViewModel.artists(albums: albums)
            let playCounts = sort == .mostPlayed ? LibraryViewModel.artistPlayCounts(period: period) : nil
            let lastPlayed = sort == .recentlyPlayed ? LibraryViewModel.artistLastPlayedMap(meta: meta) : nil
            let sorted = LibraryViewModel.sortedArtists(items, sort: sort, playCounts: playCounts, lastPlayed: lastPlayed)
            let titles = canIndex ? LibraryViewModel.indexTitles(for: sorted.map(\.name)) : []
            return ArtistsWarmResult(
                sorted: sorted,
                firstAlbums: LibraryViewModel.firstAlbumIndex(albums: albums),
                index: IndexWarm(key: key, titles: titles)
            )
        }.value
        guard isCurrentWarm(.artists, generation: generation, token: token) else { return }
        cacheLock.withLock {
            cachedSortedArtists = result.sorted
            cachedFirstAlbumByArtist = result.firstAlbums
            if canIndex, result.index.key == key { cachedIndexTitles[.artists] = (result.index.key, result.index.titles) }
        }
    }

    private func warmGenres(generation: Int, token: Int) async {
        if CleanLibrarySetting.isEnabled {
            await SongVersions.shared.waitUntilBuilt()
            guard isCurrentWarm(.genres, generation: generation, token: token) else { return }
        }
        let albums = library.albums
        let sort = genreSort
        let key = currentIndexKey(segment: .genres)
        let canIndex = searchQuery.isEmpty
        let built = await Task.detached(priority: .utility) { () -> ([GenreItem], IndexWarm) in
            let items = LibraryGenres.items(albums)
            let sorted = LibraryViewModel.sortedGenres(items, sort: sort)
            let titles = canIndex ? LibraryViewModel.indexTitles(for: sorted.map(\.name)) : []
            return (items, IndexWarm(key: key, titles: titles))
        }.value
        guard isCurrentWarm(.genres, generation: generation, token: token) else { return }
        cacheLock.withLock {
            cachedGenres = built.0
            if canIndex, built.1.key == key { cachedIndexTitles[.genres] = (built.1.key, built.1.titles) }
        }
    }

    private func warmPlaylists(generation: Int, token: Int) async {
        if CleanLibrarySetting.isEnabled {
            await SongVersions.shared.waitUntilBuilt()
            guard isCurrentWarm(.playlists, generation: generation, token: token) else { return }
        }
        let tracks = library.allTracks
        let fetch = Task.detached(priority: .utility) { () -> PlaylistsWarmResult in
            let playlists = LibraryViewModel.fetchPlaylists()
            let folders = LibraryViewModel.fetchPlaylistFolders()
            let suggestions = SuggestedPlaylistService.build(pool: CleanLibrarySetting.uniquePool(tracks))
            return PlaylistsWarmResult(playlists: playlists, folders: folders, suggestions: suggestions)
        }
        let smart = await SmartPlaylistLibrary.items()
        let fetched = await fetch.value
        guard isCurrentWarm(.playlists, generation: generation, token: token) else { return }
        cachedPlaylists = fetched.playlists
        cachedFolders = fetched.folders
        cachedSuggestions = fetched.suggestions
        smartPlaylists = smart
        suggestionsLoading = false
    }
}
