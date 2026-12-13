import CarPlay
import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

extension CarPlayBrowser {

    static var maximumItems: Int { max(CPListTemplate.maximumItemCount, 1) }
    static var maximumSections: Int { max(CPListTemplate.maximumSectionCount, 1) }

    func fillHome(_ feed: HomeFeed) {
        var sections: [CPListSection] = []
        let start = [
            actionRow(String(localized: "Shuffle My Music"), symbol: "shuffle") { [weak self] in self?.shuffleLibrary() },
            actionRow(String(localized: "Library Radio"), symbol: "dot.radiowaves.left.and.right") { [weak self] in
                guard let self, self.allowsPlayback() else { return }
                self.player.playLibraryRadio()
                self.showNowPlaying()
            },
        ]
        sections.append(CPListSection(items: start))
        var covered: [(item: CPListItem, cover: CarPlayArtwork.Cover?)] = []
        let jumps = feed.jumpBackIn.map { entry in
            let item = jumpRow(entry)
            covered.append((item, entry.coverAlbums.first.map(Self.cover)))
            return item
        }
        if !jumps.isEmpty { sections.append(CPListSection(items: jumps, header: String(localized: "Jump Back In"), sectionIndexTitle: nil)) }
        let mixes = feed.mixes.filter { !$0.tracks.isEmpty }.map { mix in
            let item = actionRow(mix.title, symbol: mix.systemImage, detail: mix.subtitle) { [weak self] in
                self?.play(mix: mix)
            }
            covered.append((item, mix.tracks.first.map(Self.cover)))
            return item
        }
        if !mixes.isEmpty { sections.append(CPListSection(items: mixes, header: String(localized: "Made for You"), sectionIndexTitle: nil)) }
        homeTab.updateSections(sections)
        artwork.fill(covered, for: homeTab)
    }

    func fillAlbums(_ albums: [Album]) {
        albumsTab.emptyViewTitleVariants = [String(localized: "Your library is empty")]
        albumsTab.emptyViewSubtitleVariants = [String(localized: "Your Flaccy library is empty. Open Flaccy to add music.")]
        let shelves = CarPlayCatalog.shelves(albums) { $0.title }
        fill(albumsTab, shelves: shelves, title: String(localized: "Albums"), row: { [unowned self] in self.albumRow($0) })
    }

    func fillArtists(_ artists: [CarPlayArtist]) {
        artistsTab.emptyViewTitleVariants = [String(localized: "Your library is empty")]
        let shelves = CarPlayCatalog.shelves(artists) { $0.name }
        fill(artistsTab, shelves: shelves, title: String(localized: "Artists"), row: { [unowned self] in self.artistRow($0) })
    }

    func fillGenres(_ genres: [GenreItem]) {
        genresTab.emptyViewTitleVariants = [String(localized: "Your library is empty")]
        var covered: [(item: CPListItem, cover: CarPlayArtwork.Cover?)] = []
        let rows = genres.prefix(Self.maximumItems).map { genre in
            let item = linkRow(genre.name, detail: String(localized: "\(genre.albumCount) albums")) { [weak self] in
                self?.openGenre(key: genre.key, name: genre.name)
            }
            covered.append((item, genre.covers.first.map { CarPlayArtwork.Cover(title: $0.title, artist: $0.artist) }))
            return item
        }
        genresTab.updateSections([CPListSection(items: rows)])
        artwork.fill(covered, for: genresTab)
    }

    func fillPlaylists() async {
        playlistsTab.emptyViewTitleVariants = [String(localized: "Nothing here yet")]
        let records = (try? DatabaseManager.shared.fetchAllPlaylists()) ?? []
        let smart = await SmartPlaylistLibrary.items()
        var covered: [(item: CPListItem, cover: CarPlayArtwork.Cover?)] = []
        let plain = records.compactMap { record -> CPListItem? in
            guard let id = record.id else { return nil }
            let item = linkRow(record.name, detail: nil) { [weak self] in self?.openPlaylist(id: id, name: record.name) }
            covered.append((item, CarPlayArtwork.Cover(title: PlaylistCover.title(forPlaylist: id), artist: PlaylistCover.artist)))
            return item
        }
        let smartRows = smart.map { entry in
            let item = linkRow(entry.name, detail: String(localized: "Smart Playlist")) { [weak self] in
                self?.openSmartPlaylist(id: entry.id, name: entry.name)
            }
            covered.append((item, entry.covers.first.map { CarPlayArtwork.Cover(title: $0.title, artist: $0.artist) }))
            return item
        }
        let budget = Self.maximumItems
        var sections: [CPListSection] = []
        if !plain.isEmpty { sections.append(CPListSection(items: Array(plain.prefix(budget)))) }
        let left = budget - min(plain.count, budget)
        if left > 0, !smartRows.isEmpty { sections.append(CPListSection(items: Array(smartRows.prefix(left)))) }
        playlistsTab.updateSections(sections)
        artwork.fill(covered, for: playlistsTab)
    }

    func openAlbum(_ album: Album) {
        let template = CPListTemplate(title: album.title, sections: [])
        let context = HomeFeedBuilder.albumContext(album)
        let tracks = album.tracks
        let shuffle = actionRow(String(localized: "Shuffle"), symbol: "shuffle") { [weak self] in
            self?.play(tracks, context: context, shuffled: true)
        }
        let songs = tracks.prefix(Self.maximumItems - 1).enumerated().map { index, track in
            songRow(track, detail: songDetail(track, albumArtist: album.artist)) { [weak self] in
                self?.play(tracks, at: index, context: context)
            }
        }
        template.updateSections([CPListSection(items: [shuffle]), CPListSection(items: songs, header: album.artist, sectionIndexTitle: nil)])
        push(template)
    }

    func openArtist(_ artist: CarPlayArtist) {
        let template = CPListTemplate(title: artist.name, sections: [])
        let shuffle = actionRow(String(localized: "Shuffle All"), symbol: "shuffle") { [weak self] in
            self?.play(CleanLibrarySetting.uniquePool(artist.tracks), context: nil, shuffled: true)
        }
        var covered: [(item: CPListItem, cover: CarPlayArtwork.Cover?)] = []
        let rows = artist.albums.prefix(Self.maximumItems - 1).map { album in
            let item = linkRow(album.title, detail: album.year.map { String($0.prefix(4)) }) { [weak self] in
                self?.openAlbum(album)
            }
            covered.append((item, Self.cover(album)))
            return item
        }
        template.updateSections([CPListSection(items: [shuffle]), CPListSection(items: rows)])
        push(template)
        artwork.fill(covered, for: template)
    }

    func openGenre(key: String, name: String) {
        guard let genre = LibraryGenres.genre(key: key, in: albums) else { return }
        let template = CPListTemplate(title: name, sections: [])
        let tracks = LibraryGenres.tracks(of: genre.albums)
        let shuffle = actionRow(String(localized: "Shuffle"), symbol: "shuffle") { [weak self] in
            self?.play(tracks, context: nil, shuffled: true)
        }
        var covered: [(item: CPListItem, cover: CarPlayArtwork.Cover?)] = []
        let rows = genre.albums.prefix(Self.maximumItems - 1).map { album in
            let item = linkRow(album.title, detail: album.artist) { [weak self] in self?.openAlbum(album) }
            covered.append((item, Self.cover(album)))
            return item
        }
        template.updateSections([CPListSection(items: [shuffle]), CPListSection(items: rows)])
        push(template)
        artwork.fill(covered, for: template)
    }

    func openPlaylist(id: Int64, name: String) {
        let tracks = HomeFeedBuilder.playlistTracks(id: id, library: Library.shared.allTracks, database: .shared)
        openTrackList(title: name, tracks: tracks, context: PlaylistCommands.context(id: id, name: name))
    }

    func openSmartPlaylist(id: Int64, name: String) {
        Task { [weak self] in
            guard let loaded = await SmartPlaylistLibrary.load(id: id) else { return }
            self?.openTrackList(title: name, tracks: loaded.tracks, context: SmartPlaylistLibrary.context(id: id, name: name))
        }
    }

    /// A playlist's page: Shuffle, then its songs, each with its own cover so a mixed list reads at a glance.
    func openTrackList(title: String, tracks: [Track], context: PlaybackContext) {
        let template = CPListTemplate(title: title, sections: [])
        template.emptyViewTitleVariants = [String(localized: "Nothing here yet")]
        guard !tracks.isEmpty else {
            push(template)
            return
        }
        let shuffle = actionRow(String(localized: "Shuffle"), symbol: "shuffle") { [weak self] in
            self?.play(tracks, context: context, shuffled: true)
        }
        var covered: [(item: CPListItem, cover: CarPlayArtwork.Cover?)] = []
        let rows = tracks.prefix(Self.maximumItems - 1).enumerated().map { index, track in
            let item = songRow(track, detail: track.artist) { [weak self] in
                self?.play(tracks, at: index, context: context)
            }
            covered.append((item, Self.cover(track)))
            return item
        }
        template.updateSections([CPListSection(items: [shuffle]), CPListSection(items: rows)])
        push(template)
        artwork.fill(covered, for: template)
    }

    func albumContaining(_ track: Track) -> Album? {
        albums.first { album in album.tracks.contains { $0.fileURL == track.fileURL } }
    }

    static func cover(_ album: Album) -> CarPlayArtwork.Cover {
        CarPlayArtwork.Cover(title: album.title, artist: album.artist)
    }

    static func cover(_ track: Track) -> CarPlayArtwork.Cover {
        CarPlayArtwork.Cover(title: track.albumTitle, artist: track.credit)
    }

    private func fill<Element: Sendable>(
        _ tab: CPListTemplate, shelves: [CarPlayShelf<Element>], title: String,
        row: @escaping (Element) -> (item: CPListItem, cover: CarPlayArtwork.Cover?)
    ) {
        switch CarPlayCatalog.layout(shelves, maximumItems: Self.maximumItems, maximumSections: Self.maximumSections) {
        case .sections(let fitted):
            var covered: [(item: CPListItem, cover: CarPlayArtwork.Cover?)] = []
            let sections = fitted.map { shelf in
                let rows = shelf.elements.map(row)
                covered += rows
                return CPListSection(items: rows.map(\.item), header: shelf.letter, sectionIndexTitle: shelf.letter)
            }
            tab.updateSections(sections)
            artwork.fill(covered, for: tab)
        case .letters(let fitted):
            let letters = fitted.map { shelf in
                let item = CPListItem(text: shelf.letter, detailText: nil)
                item.accessoryType = .disclosureIndicator
                item.handler = { [weak self] _, completion in
                    MainActor.assumeIsolated { self?.openShelf(shelf, title: "\(title) · \(shelf.letter)", row: row) }
                    completion()
                }
                return item
            }
            tab.updateSections([CPListSection(items: letters)])
        }
    }

    private func openShelf<Element: Sendable>(
        _ shelf: CarPlayShelf<Element>, title: String, row: @escaping (Element) -> (item: CPListItem, cover: CarPlayArtwork.Cover?)
    ) {
        let rows = shelf.elements.map(row)
        let template = CPListTemplate(title: title, sections: [CPListSection(items: rows.map(\.item))])
        push(template)
        artwork.fill(rows, for: template)
    }

    private func albumRow(_ album: Album) -> (item: CPListItem, cover: CarPlayArtwork.Cover?) {
        let item = linkRow(album.title, detail: album.artist) { [weak self] in self?.openAlbum(album) }
        return (item, Self.cover(album))
    }

    private func artistRow(_ artist: CarPlayArtist) -> (item: CPListItem, cover: CarPlayArtwork.Cover?) {
        let item = linkRow(artist.name, detail: String(localized: "\(artist.albums.count) albums")) { [weak self] in
            self?.openArtist(artist)
        }
        return (item, artist.albums.last.map(Self.cover))
    }

    private func jumpRow(_ entry: HomeFeed.Item) -> CPListItem {
        let context = entry.context
        let subtitle = context.subtitle.isEmpty ? nil : context.subtitle
        switch context.kind {
        case .album:
            return linkRow(context.title, detail: subtitle) { [weak self] in
                guard let album = entry.coverAlbums.first else { return }
                self?.openAlbum(album)
            }
        case .playlist:
            return linkRow(context.title, detail: subtitle) { [weak self] in
                if context.id.hasPrefix("smart:"), let id = Int64(context.id.dropFirst("smart:".count)) {
                    self?.openSmartPlaylist(id: id, name: context.title)
                } else if let id = Int64(context.id) {
                    self?.openPlaylist(id: id, name: context.title)
                }
            }
        case .mix, .radio, .queue:
            let item = actionRow(context.title, symbol: "play.fill", detail: subtitle) { [weak self] in
                self?.resume(context)
            }
            return item
        }
    }

    private func resume(_ context: PlaybackContext) {
        guard allowsPlayback() else { return }
        switch context.kind {
        case .radio:
            if context.id.hasPrefix("artist:") {
                let key = String(context.id.dropFirst("artist:".count))
                let seed = Library.shared.allTracks.first { HomeKeys.fold($0.artist) == key }?.artist ?? key
                player.startStation(seedArtist: seed)
            } else {
                player.playLibraryRadio()
            }
            showNowPlaying()
        case .mix:
            if context.id == FlaccyMix.crateDig.rawValue {
                player.playCrateDig()
                showNowPlaying()
            } else {
                Task { [weak self] in
                    let inputs = HomeFeedInputs.current()
                    let feed = await Task.detached(priority: .userInitiated) { HomeFeedBuilder.build(inputs) }.value
                    guard let mix = feed.mixes.first(where: { $0.id == context.id }) else {
                        self?.alert(String(localized: "That mix isn't ready yet. Flaccy builds it from what you play, so listen for a while first."))
                        return
                    }
                    self?.play(mix: mix)
                }
            }
        case .album, .playlist, .queue:
            break
        }
    }

    private func play(mix: SuggestedPlaylist) {
        if mix.id == FlaccyMix.crateDig.rawValue {
            guard allowsPlayback() else { return }
            player.playCrateDig()
            showNowPlaying()
            return
        }
        play(mix.tracks, context: PlaybackContext(kind: .mix, id: mix.id, title: mix.title, subtitle: mix.subtitle))
    }

    private func shuffleLibrary() {
        Task { [weak self] in
            let pool = await IntentLibrary.tracks()
            let shuffled = await IntentLibrary.offMain { CleanLibrarySetting.uniquePool(pool).shuffled() }
            guard let self else { return }
            guard !shuffled.isEmpty else {
                self.alert(String(localized: "Your Flaccy library is empty. Open Flaccy to add music."))
                return
            }
            self.play(shuffled, context: nil)
        }
    }

    private func songDetail(_ track: Track, albumArtist: String) -> String {
        let length = Duration.seconds(track.duration).formatted(.time(pattern: .minuteSecond))
        guard track.artist != albumArtist, !track.artist.isEmpty else { return length }
        return String(localized: "\(track.artist) · \(length)")
    }
}
