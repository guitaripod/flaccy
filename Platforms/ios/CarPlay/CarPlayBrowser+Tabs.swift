import CarPlay
import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

extension CarPlayBrowser {

    private static let shelfRows = 12

    private var maxItems: Int { max(1, CPListTemplate.maximumItemCount) }
    private var maxSections: Int { max(1, CPListTemplate.maximumSectionCount) }

    func showHome(_ catalog: CarPlayCatalog) {
        guard catalog.trackCount > 0 else { return showEmptyLibrary(on: home) }
        let shuffle = row(CarPlayCopy.shuffleMyMusic, image: symbol("shuffle")) { [weak self] in self?.shuffleLibrary() }
        let radio = row(CarPlayCopy.libraryRadio, image: symbol("dot.radiowaves.left.and.right")) { [weak self] in
            self?.startStation({ $0.playLibraryRadio() }, named: "Library Radio")
        }
        var sections = [CPListSection(items: [shuffle, radio])]
        var covered: [(CPListItem, CarPlayCover?)] = []

        let jump = catalog.feed.jumpBackIn.prefix(Self.shelfRows).map { item in
            coverRow(item.context.title, detail: Self.nonEmpty(item.context.subtitle), cover: item.coverAlbums.first.map(CarPlayCover.init(album:)), opens: false) { [weak self] in
                self?.play(item.context)
            }
        }
        let mixes = catalog.feed.mixes.prefix(Self.shelfRows).map { mix in
            coverRow(mix.title, detail: Self.nonEmpty(mix.subtitle), cover: Self.firstCover(of: mix.tracks), opens: false) { [weak self] in
                self?.play(mix)
            }
        }
        let added = catalog.feed.recentlyAdded.prefix(Self.shelfRows).map { album in
            coverRow(album.title, detail: album.artist, cover: CarPlayCover(album: album), opens: true) { [weak self] in
                self?.openAlbum(album)
            }
        }
        for (header, rows) in [(CarPlayCopy.jumpBackIn, jump), (CarPlayCopy.madeForYou, mixes), (CarPlayCopy.recentlyAdded, added)] where !rows.isEmpty {
            sections.append(CPListSection(items: rows.map(\.0), header: header, sectionIndexTitle: nil))
            covered += rows
        }
        home.updateSections(Array(sections.prefix(maxSections)))
        fillCovers(covered, on: home)
    }

    func showAlbums(_ catalog: CarPlayCatalog) {
        guard catalog.trackCount > 0 else { return showEmptyLibrary(on: albums) }
        let shelf = CarPlayShelf.plan(catalog.albums, name: \.title, maxItems: maxItems, maxSections: maxSections)
        fill(albums, shelf: shelf, detail: { CarPlayCopy.albums($0) }, cover: { CarPlayCover(album: $0) }) { [weak self] album in
            self?.albumRow(album, detail: album.artist)
        }
    }

    func showArtists(_ catalog: CarPlayCatalog) {
        guard catalog.trackCount > 0 else { return showEmptyLibrary(on: artists) }
        let shelf = CarPlayShelf.plan(catalog.artists, name: \.name, maxItems: maxItems, maxSections: maxSections)
        fill(artists, shelf: shelf, detail: { _ in nil }, cover: { $0.albums.first.map(CarPlayCover.init(album:)) }) { [weak self] artist in
            self?.coverRow(artist.name, detail: CarPlayCopy.albums(artist.albums.count), cover: artist.albums.first.map(CarPlayCover.init(album:)), opens: true) {
                self?.openArtist(artist)
            }
        }
    }

    func showPlaylists(_ catalog: CarPlayCatalog) {
        guard !catalog.playlists.isEmpty else {
            playlists.emptyViewTitleVariants = [CarPlayCopy.nothingHereYet]
            playlists.emptyViewSubtitleVariants = [CarPlayCopy.noPlaylistsDetail]
            playlists.updateSections([])
            return
        }
        let rows = catalog.playlists.prefix(maxItems).map { playlist in
            let count = CarPlayCopy.songs(playlist.songCount)
            let detail = playlist.kind == .smart ? "\(CarPlayCopy.smartPlaylist) · \(count)" : count
            return coverRow(playlist.name, detail: detail, cover: playlist.cover, opens: true) { [weak self] in
                self?.openPlaylist(playlist)
            }
        }
        playlists.updateSections([CPListSection(items: rows.map(\.0))])
        fillCovers(Array(rows), on: playlists)
    }

    private func showEmptyLibrary(on template: CPListTemplate) {
        template.emptyViewTitleVariants = [CarPlayCopy.libraryEmpty]
        template.emptyViewSubtitleVariants = [CarPlayCopy.addMusicOnPhone]
        template.updateSections([])
    }

    /// Lays a shelf onto `template`: alphabetical sections when it fits, else a row per letter that opens its list.
    private func fill<Element>(
        _ template: CPListTemplate,
        shelf: CarPlayShelf<Element>,
        detail: @escaping (Int) -> String?,
        cover: @escaping (Element) -> CarPlayCover?,
        row makeRow: @escaping (Element) -> (CPListItem, CarPlayCover?)?
    ) {
        switch shelf {
        case .sections(let runs):
            var covered: [(CPListItem, CarPlayCover?)] = []
            let sections = runs.map { run in
                let rows = run.elements.compactMap(makeRow)
                covered += rows
                return CPListSection(items: rows.map(\.0), header: run.title, sectionIndexTitle: run.letter)
            }
            template.updateSections(sections)
            fillCovers(covered, on: template)
        case .letters(let runs):
            let rows = runs.map { run in
                coverRow(run.title, detail: detail(run.elements.count), cover: run.elements.first.flatMap(cover), opens: true) { [weak self] in
                    self?.openRun(run, title: run.title, row: makeRow)
                }
            }
            template.updateSections([CPListSection(items: rows.map(\.0))])
            fillCovers(rows, on: template)
        }
    }

    private func openRun<Element>(_ run: CarPlayShelf<Element>.Run, title: String, row makeRow: (Element) -> (CPListItem, CarPlayCover?)?) {
        let rows = run.elements.prefix(maxItems).compactMap(makeRow)
        let page = CPListTemplate(title: title, sections: [CPListSection(items: rows.map(\.0))])
        push(page)
        fillCovers(rows, on: page)
    }

    private func albumRow(_ album: Album, detail: String?) -> (CPListItem, CarPlayCover?) {
        coverRow(album.title, detail: detail, cover: CarPlayCover(album: album), opens: true) { [weak self] in
            self?.openAlbum(album)
        }
    }

    func openAlbum(_ album: Album) {
        let context = HomeFeedBuilder.albumContext(album)
        let tracks = album.tracks
        let shuffle = row(CarPlayCopy.shuffle, image: symbol("shuffle")) { [weak self] in
            self?.start(tracks, context: context, shuffled: true)
        }
        let artists = Set(tracks.map { HomeKeys.fold($0.artist) })
        let discs = Set(tracks.map { $0.discNumber ?? 1 })
        var sections = [CPListSection(items: [shuffle])]
        var current: (disc: Int, rows: [CPListItem])?
        for (index, track) in tracks.prefix(maxItems - 1).enumerated() {
            let detail = artists.count > 1 ? track.artist : Self.duration(track.duration)
            let item = trackRow(track, detail: detail) { [weak self] in
                self?.start(tracks, at: index, context: context)
            }
            let disc = track.discNumber ?? 1
            if let open = current, open.disc == disc {
                current?.rows.append(item)
            } else {
                if let open = current {
                    sections.append(Self.discSection(open, labelled: discs.count > 1))
                }
                current = (disc, [item])
            }
        }
        if let open = current {
            sections.append(Self.discSection(open, labelled: discs.count > 1))
        }
        push(CPListTemplate(title: album.title, sections: Array(sections.prefix(maxSections))))
    }

    private static func discSection(_ disc: (disc: Int, rows: [CPListItem]), labelled: Bool) -> CPListSection {
        CPListSection(items: disc.rows, header: labelled ? CarPlayCopy.disc(disc.disc) : nil, sectionIndexTitle: nil)
    }

    func openArtist(_ artist: CarPlayCatalog.Artist) {
        let shuffle = row(CarPlayCopy.shuffleAll, image: symbol("shuffle")) { [weak self] in
            self?.shuffleArtist(artist)
        }
        let rows = artist.albums.prefix(maxItems - 1).map { albumRow($0, detail: $0.year) }
        let page = CPListTemplate(title: artist.name, sections: [CPListSection(items: [shuffle] + rows.map(\.0))])
        push(page)
        fillCovers(Array(rows), on: page)
    }

    func openPlaylist(_ playlist: CarPlayCatalog.Playlist) {
        Task { [weak self] in
            guard let self else { return }
            let loaded = await tracks(of: playlist)
            let shuffle = row(CarPlayCopy.shuffle, image: symbol("shuffle")) { [weak self] in
                self?.start(loaded.tracks, context: loaded.context, shuffled: true)
            }
            let rows = loaded.tracks.prefix(maxItems - 1).enumerated().map { index, track in
                trackRow(track, detail: track.artist) { [weak self] in
                    self?.start(loaded.tracks, at: index, context: loaded.context)
                }
            }
            let page = CPListTemplate(title: playlist.name, sections: loaded.tracks.isEmpty ? [] : [CPListSection(items: [shuffle] + rows)])
            page.emptyViewTitleVariants = [CarPlayCopy.nothingHereYet]
            push(page)
        }
    }

    func openUpNext() {
        let queue = player.queue
        let first = player.currentIndex + 1
        let upcoming = first < queue.count ? Array(queue[first...].prefix(maxItems).enumerated()) : []
        let rows = upcoming.map { offset, track in
            trackRow(track, detail: track.artist) { [weak self] in
                guard let self, self.allowsPlayback() else { return }
                self.player.jumpToIndex(first + offset)
                self.showNowPlaying()
            }
        }
        let page = CPListTemplate(title: CarPlayCopy.upNext, sections: rows.isEmpty ? [] : [CPListSection(items: rows)])
        page.emptyViewTitleVariants = [CarPlayCopy.nothingHereYet]
        push(page)
    }

    func openPlayingAlbum() {
        guard let track = player.currentTrack else { return }
        let album = catalog?.albums.first { $0.tracks.contains { $0.fileURL == track.fileURL } }
            ?? catalog?.albums.first { $0.title == track.albumTitle && $0.artist == track.credit }
        guard let album else { return }
        openAlbum(album)
    }

    private func tracks(of playlist: CarPlayCatalog.Playlist) async -> (tracks: [Track], context: PlaybackContext) {
        switch playlist.kind {
        case .saved:
            let pool = Library.shared.allTracks
            let id = playlist.id
            let tracks = await IntentLibrary.offMain { HomeFeedBuilder.playlistTracks(id: id, library: pool, database: .shared) }
            return (tracks, PlaybackContext(kind: .playlist, id: String(id), title: playlist.name, subtitle: ""))
        case .smart:
            let tracks = await SmartPlaylistLibrary.load(id: playlist.id)?.tracks ?? []
            return (tracks, SmartPlaylistLibrary.context(id: playlist.id, name: playlist.name))
        }
    }

    private func shuffleLibrary() {
        guard allowsPlayback() else { return }
        let pool = Library.shared.allTracks
        Task {
            let shuffled = await IntentLibrary.offMain { CleanLibrarySetting.uniquePool(pool).shuffled() }
            start(shuffled, context: nil)
        }
    }

    private func shuffleArtist(_ artist: CarPlayCatalog.Artist) {
        guard allowsPlayback() else { return }
        let pool = Library.shared.allTracks
        let id = artist.id
        Task {
            let tracks = await IntentLibrary.offMain { ArtistEntity.tracks(by: id, in: CleanLibrarySetting.uniquePool(pool)) }
            start(tracks, context: nil, shuffled: true)
        }
    }

    /// Starts what a Jump Back In entry names, the way Home's tile does.
    private func play(_ context: PlaybackContext) {
        switch context.kind {
        case .radio:
            guard context.id.hasPrefix("artist:") else {
                return startStation({ $0.playLibraryRadio() }, named: "Library Radio")
            }
            let key = String(context.id.dropFirst("artist:".count))
            let seed = Library.shared.allTracks.first { HomeKeys.fold($0.artist) == key }?.artist ?? key
            startStation({ $0.startStation(seedArtist: seed) }, named: "station \(seed)")
        case .mix:
            if let mix = catalog?.feed.mixes.first(where: { $0.id == context.id }) {
                play(mix)
            } else if context.id == "crate-dig" {
                startStation({ $0.playCrateDig() }, named: "Crate Dig")
            }
        case .album:
            guard let album = catalog?.feed.jumpBackIn.first(where: { $0.context == context })?.coverAlbums.first else { return }
            start(album.tracks, context: context)
        case .playlist:
            guard let playlist = catalog?.playlists.first(where: { Self.context(of: $0) == context.id }) else { return }
            Task {
                let loaded = await tracks(of: playlist)
                start(loaded.tracks, context: loaded.context)
            }
        case .queue:
            break
        }
    }

    private func play(_ mix: SuggestedPlaylist) {
        guard mix.id != "crate-dig" else {
            return startStation({ $0.playCrateDig() }, named: "Crate Dig")
        }
        start(mix.tracks, context: PlaybackContext(kind: .mix, id: mix.id, title: mix.title, subtitle: mix.subtitle))
    }

    private static func context(of playlist: CarPlayCatalog.Playlist) -> String {
        playlist.kind == .smart ? "smart:\(playlist.id)" : String(playlist.id)
    }

    private static func firstCover(of tracks: [Track]) -> CarPlayCover? {
        tracks.first.map { CarPlayCover(title: $0.albumTitle, artist: $0.credit) }
    }

    private static func nonEmpty(_ text: String) -> String? {
        text.isEmpty ? nil : text
    }

    private static func duration(_ seconds: TimeInterval) -> String? {
        guard seconds.isFinite, seconds > 0 else { return nil }
        return Duration.seconds(seconds.rounded()).formatted(.time(pattern: .minuteSecond))
    }
}

extension CarPlayBrowser: CPNowPlayingTemplateObserver {

    func configureNowPlaying() {
        let nowPlaying = CPNowPlayingTemplate.shared
        nowPlaying.isUpNextButtonEnabled = true
        nowPlaying.upNextTitle = CarPlayCopy.upNext
        nowPlaying.isAlbumArtistButtonEnabled = true
        nowPlaying.updateNowPlayingButtons([
            CPNowPlayingShuffleButton { [weak self] _ in
                MainActor.assumeIsolated { self?.player.toggleShuffle() }
            },
            CPNowPlayingRepeatButton { [weak self] _ in
                MainActor.assumeIsolated { self?.player.cycleRepeatMode() }
            }
        ])
        nowPlaying.add(self)
    }

    func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        openUpNext()
    }

    func nowPlayingTemplateAlbumArtistButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        openPlayingAlbum()
    }
}
