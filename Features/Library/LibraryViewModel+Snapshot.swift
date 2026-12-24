import Combine
import MidgarCore
import FlaccyCore

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

extension LibraryViewModel {

    func buildSnapshot() -> Snapshot {
        var snapshot = Snapshot()
        let query = LibrarySearch.Query(searchQuery)
        switch currentSegment {
        case .albums:
            let all = filteredAlbums(sortedAlbums)
            let filtered = matchingAlbums(all, query: query)
            visibleAlbums = filtered
            let showsRecentShelf = query.isEmpty && filter == .all && albumsLayoutMode == .grid
                && albumSort == .title && !library.albums.isEmpty
            let recent = showsRecentShelf ? recentlyPlayedAlbums : []
            if !recent.isEmpty {
                snapshot.appendSections([0, 1])
                snapshot.appendItems(recent.map { .recentAlbum($0) }, toSection: 0)
                snapshot.appendItems(filtered.map { .album($0) }, toSection: 1)
            } else {
                snapshot.appendSections([0])
                snapshot.appendItems(filtered.map { .album($0) })
            }
            repaint(retitledItems(albums: filtered, recent: recent), in: &snapshot)
        case .songs:
            snapshot.appendSections([0])
            let base = filteredSongs(sortedSongs)
            var songs: [Track]
            if query.isEmpty, filter == .all, source == nil,
               let clean = cachedCleanSongs, clean.source == base {
                songs = clean.tracks
                duplicateCopies = clean.copies
            } else {
                songs = matchingSongs(base, query: query)
                songs = collapsingDuplicates(in: songs)
            }
            visibleSongs = songs
            snapshot.appendItems(songs.map { .song($0) })
            repaint(revisedSongItems(in: songs), in: &snapshot)
        case .artists:
            snapshot.appendSections([0])
            let filtered = matchingArtists(sortedArtists, query: query)
            snapshot.appendItems(filtered.map { .artist($0) })
        case .genres:
            snapshot.appendSections([0])
            let filtered = matchingGenres(sortedGenres, query: query)
            snapshot.appendItems(filtered.map { .genre($0) })
            repaint(redrawnGenreItems(filtered), in: &snapshot)
        case .playlists:
            let smart = smartPlaylists.filter { query.matches(fields: [$0.name]) }
            let filtered = matchingPlaylists(playlists, query: query)
            let folderRecords = folders
            let groups = PlaylistFolders.groups(
                folders: folderRecords.compactMap { folder in
                    folder.id.map {
                        PlaylistFolders.Folder(id: $0, name: folder.name, position: folder.position, createdAt: folder.createdAt)
                    }
                },
                playlists: filtered.map {
                    PlaylistFolders.Playlist(id: $0.id, folderId: $0.folderId, createdAt: $0.createdAt)
                },
                smartPlaylistIds: smart.map(\.id)
            )
            let playlistsByID = Dictionary(filtered.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let smartByID = Dictionary(smart.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var counts: [Int64: Int] = [:]
            var repaintItems: [LibraryItem] = []
            for group in groups {
                if let folder = group.folder {
                    counts[folder.id] = group.playlistIds.count
                    snapshot.appendSections([Int(folder.id)])
                    guard query.isEmpty, isPlaylistFolderCollapsed(folder.id) else {
                        let items = group.playlistIds.compactMap { playlistsByID[$0].map { LibraryItem.playlist($0) } }
                        repaintItems.append(contentsOf: items)
                        snapshot.appendItems(items, toSection: Int(folder.id))
                        continue
                    }
                    continue
                }
                snapshot.appendSections([0])
                var rootItems: [LibraryItem] = []
                if query.isEmpty {
                    #if !canImport(UIKit)
                    rootItems.append(.charts)
                    #endif
                    rootItems.append(.wantlist)
                    rootItems.append(contentsOf: (cachedSuggestions ?? []).map { .suggestedPlaylist($0) })
                }
                let smartItems = group.smartPlaylistIds.compactMap { smartByID[$0].map { LibraryItem.smartPlaylist($0) } }
                let playlistItems = group.playlistIds.compactMap { playlistsByID[$0].map { LibraryItem.playlist($0) } }
                rootItems.append(contentsOf: smartItems)
                rootItems.append(contentsOf: playlistItems)
                repaintItems.append(contentsOf: smartItems)
                repaintItems.append(contentsOf: playlistItems)
                snapshot.appendItems(rootItems, toSection: 0)
            }
            playlistFolderCounts = counts
            repaint(repaintItems, in: &snapshot)
        }
        emptyState = computeEmptyState(itemCount: snapshot.numberOfItems)
        return snapshot
    }

    /// The songs on servers behind what Albums or Songs shows right now, in the order it shows them and each song once.
    /// Worked out off the main thread, since the list may be the whole library.
    func shownRemotePaths() async -> [String] {
        let songs = currentSegment == .songs ? visibleSongs : []
        let albums = currentSegment == .albums ? visibleAlbums : []
        return await Task.detached(priority: .userInitiated) {
            songs.compactMap { $0.remoteSong?.path }
                + albums.flatMap { CleanLibrarySetting.eachSongOnce(in: $0).tracks.compactMap { $0.remoteSong?.path } }
        }.value
    }

    /// Repaints rows in place. UIKit reconfigures a cell without rebuilding it;
    /// AppKit's snapshot has no such call, so the Mac reloads the same rows.
    func repaint(_ items: [LibraryItem], in snapshot: inout Snapshot) {
        guard !items.isEmpty else { return }
        #if canImport(UIKit)
        snapshot.reconfigureItems(items)
        #else
        snapshot.reloadItems(items)
        #endif
    }

    /// The album rows whose identity held but whose words changed — a Groq
    /// retitle during the Debut's second act, a year arriving from enrichment.
    /// The diff moves such a row rather than replacing it, which is the point,
    /// but a moved row is never re-rendered; only an explicit reconfigure
    /// repaints one.
    func retitledItems(albums: [Album], recent: [Album]) -> [LibraryItem] {
        var next = [String: String](minimumCapacity: albums.count + recent.count)
        var changed: [LibraryItem] = []

        cacheLock.lock()
        defer { cacheLock.unlock() }

        func note(_ album: Album, as item: (Album) -> LibraryItem) {
            let key = LibraryItem.identity(of: album)
            let signature = LibraryItem.renderSignature(of: album)
            next[key] = signature
            guard let previous = renderedAlbumSignatures[key], previous != signature else { return }
            changed.append(item(album))
        }

        for album in recent { note(album, as: LibraryItem.recentAlbum) }
        for album in albums { note(album, as: LibraryItem.album) }
        renderedAlbumSignatures = next
        return changed
    }

    func computeEmptyState(itemCount: Int) -> EmptyState {
        guard itemCount == 0 else { return .none }
        guard searchQuery.isEmpty else { return .noSearchResults(searchQuery) }
        return currentSegment == .genres && !library.albums.isEmpty ? .noGenres : .noLibrary
    }

    /// The genre rows whose name, counts or covers changed since the last
    /// snapshot: a genre keeps its identity as albums join it, so the diff
    /// alone would leave its row showing the old counts.
    func redrawnGenreItems(_ genres: [GenreItem]) -> [LibraryItem] {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        let previous = renderedGenres
        renderedGenres = Dictionary(genres.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        return genres.filter { genre in previous[genre.key].map { $0.drawsDifferently(from: genre) } ?? false }
            .map { .genre($0) }
    }

    func publishMiniPlayerState() {
        if let track = audioPlayer.currentTrack {
            miniPlayerStatePublisher.send(MiniPlayerState(track: track, isPlaying: audioPlayer.isPlaying))
        } else {
            miniPlayerStatePublisher.send(nil)
        }
    }

    /// The song rows to repaint for the re-exports announced since the last
    /// snapshot: a song keeps its identity across a new mix, so the diff would
    /// leave its row as it was.
    func revisedSongItems(in songs: [Track]) -> [LibraryItem] {
        guard !revisedSongPaths.isEmpty else { return [] }
        defer { revisedSongPaths.removeAll() }
        return songs
            .filter { revisedSongPaths.contains(LibraryPaths.relativePath(of: $0.fileURL)) }
            .map { .song($0) }
    }

    /// A song finished downloading or a download was removed, which moves it in or out of the Offline chip.
    @objc func remoteAvailabilityChanged() {
        guard filter == .offline else { return }
        publishSnapshot(intent: .refreshLibrary)
    }

    @objc func tracksRevised(_ notification: Notification) {
        let paths = notification.userInfo?[Library.RevisionKey.paths] as? [String] ?? []
        revisedSongPaths.formUnion(paths)
        publishSnapshot(intent: .refreshLibrary)
    }

    @objc func libraryDidUpdate() {
        invalidateSortCaches()
        publishSnapshot(intent: .refreshLibrary)
        if currentSegment == .playlists { reloadSmartPlaylists() }
        startPrewarming()
    }

    func invalidateSortCaches() {
        cacheLock.lock()
        cachedSortedAlbums = nil
        cachedSortedSongs = nil
        cachedCleanSongs = nil
        cachedSortedArtists = nil
        cachedGenres = nil
        cachedRecentAlbums = nil
        cachedPlaylists = nil
        cachedFolders = nil
        cachedSuggestions = nil
        cachedFilterSignals = nil
        cachedScrobbleCounts = nil
        cachedRepresentativeTracks = [:]
        cachedFirstAlbumByArtist = nil
        cachedSongSearchKeys = nil
        cachedIndexTitles.removeAll()
        cacheLock.unlock()
        prewarmGeneration += 1
        for task in segmentWarmTasks.values { task.cancel() }
        segmentWarmTasks.removeAll()
        warmTokens.removeAll()
        scrobbleCountsWarming = false
        Self.invalidateSharedMeta()
    }

    @objc func trackDidChange() {
        cachedRecentAlbums = nil
        resetRecentAlbumsWarm()
        cachedFilterSignals = nil
        Self.invalidateSharedMeta()
        if albumSort == .recentlyPlayed { cachedSortedAlbums = nil }
        if songSort == .recentlyPlayed { cachedSortedSongs = nil }
        publishMiniPlayerState()
    }

    @objc func playbackStateDidChange() {
        publishMiniPlayerState()
    }

    @objc func loadingStateChanged() {
        loadingPublisher.send(library.isLoading)
    }
}
