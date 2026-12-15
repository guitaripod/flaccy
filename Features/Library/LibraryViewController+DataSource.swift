import Combine
import MidgarCore
import FlaccyCore
import UIKit
import UniformTypeIdentifiers

extension LibraryViewController {

    /// The marks a row shows after its title, as one hand-laid-out view: a
    /// dequeued row no longer builds a stack, a badge with trait registrations
    /// and a layout solve before it can be shown.
    func badgeAccessories(
        qualityTrack: Track?, loved: Bool, scrobbleCount: Int? = nil, newMix: Bool = false, downloaded: Bool = false
    ) -> [UICellAccessory] {
        var marks = ListBadgeRow.Marks()
        marks.newMix = newMix
        marks.downloaded = downloaded
        marks.scrobbleCount = scrobbleCount
        marks.loved = loved
        marks.quality = qualityTrack
        guard newMix || downloaded || scrobbleCount != nil || loved || qualityTrack?.qualityBadge != nil else { return [] }
        let row = ListBadgeRow(marks: marks, traits: traitCollection)
        return [.customView(configuration: .init(
            customView: row,
            placement: .trailing(),
            reservedLayoutWidth: .actual,
            maintainsFixedSize: true
        ))]
    }

    func configureArtworkRow(
        cell: ListArtworkCell, title: String, subtitle: String,
        albumTitle: String, artist: String, cornerRadius: CGFloat
    ) {
        var content = UIListContentConfiguration.subtitleCell()
        content.text = title
        content.secondaryText = subtitle
        content.secondaryTextProperties.color = .flaccySecondaryLabel
        content.imageProperties.cornerRadius = ThemeShape.coverRadius(cornerRadius, side: 44)
        content.imageProperties.maximumSize = CGSize(width: 44, height: 44)
        content.imageProperties.reservedLayoutSize = CGSize(width: 44, height: 44)
        if let cached = AlbumArtworkCache.shared.thumbnail(forAlbum: albumTitle, artist: artist) {
            content.image = cached
            cell.currentArtworkKey = nil
        } else {
            content.image = UIImage(systemName: "music.note")
            content.imageProperties.tintColor = .flaccyTertiaryLabel
            let artKey = "\(albumTitle)|\(artist)"
            cell.currentArtworkKey = artKey
            AlbumArtworkCache.shared.loadThumbnail(forAlbum: albumTitle, artist: artist) { [weak cell] image in
                guard let cell, cell.currentArtworkKey == artKey, let image,
                      var updated = cell.contentConfiguration as? UIListContentConfiguration else { return }
                updated.image = image
                updated.imageProperties.tintColor = nil
                cell.contentConfiguration = updated
            }
        }
        cell.contentConfiguration = content
    }

    func configureDataSource() {
        let albumGridRegistration = UICollectionView.CellRegistration<AlbumCell, Album> { [weak self] cell, _, album in
            cell.configure(
                with: album,
                qualityTrack: self?.viewModel.representativeTrack(for: album),
                loved: self?.viewModel.isLovedAlbum(album) ?? false
            )
        }

        let albumWallRegistration = UICollectionView.CellRegistration<AlbumCell, Album> { cell, _, album in
            cell.isBareCover = true
            cell.configure(with: album)
        }

        let albumListRegistration = UICollectionView.CellRegistration<ListArtworkCell, Album> { [weak self] cell, _, album in
            self?.configureArtworkRow(
                cell: cell, title: album.title, subtitle: album.artist,
                albumTitle: album.title, artist: album.artist, cornerRadius: 6
            )
            cell.accessories = self?.badgeAccessories(
                qualityTrack: self?.viewModel.representativeTrack(for: album),
                loved: self?.viewModel.isLovedAlbum(album) ?? false
            ) ?? []
        }

        let albumCompactRegistration = UICollectionView.CellRegistration<ListArtworkCell, Album> { [weak self] cell, _, album in
            var content = UIListContentConfiguration.valueCell()
            content.text = album.title
            content.secondaryText = album.artist
            content.secondaryTextProperties.color = .flaccySecondaryLabel
            content.textProperties.font = .scaled(.subheadline, size: 15, weight: .regular)
            cell.contentConfiguration = content
            cell.currentArtworkKey = nil
            cell.accessories = self?.badgeAccessories(
                qualityTrack: self?.viewModel.representativeTrack(for: album),
                loved: self?.viewModel.isLovedAlbum(album) ?? false
            ) ?? []
        }

        let songGridRegistration = UICollectionView.CellRegistration<TrackGridCell, Track> { cell, _, track in
            cell.configure(with: track, loved: LovedTracksService.shared.isLoved(track: track))
        }

        let songCompactRegistration = UICollectionView.CellRegistration<ListArtworkCell, Track> { [weak self] cell, _, track in
            let newMix = track.showsNewMix
            let downloaded = track.isDownloadedRemote
            var content = UIListContentConfiguration.valueCell()
            content.text = track.title
            content.secondaryText = track.artist
            content.secondaryTextProperties.color = .flaccySecondaryLabel
            content.textProperties.font = .scaled(.subheadline, size: 15, weight: .regular)
            cell.contentConfiguration = content
            cell.currentArtworkKey = nil
            cell.accessories = self?.badgeAccessories(
                qualityTrack: track, loved: LovedTracksService.shared.isLoved(track: track),
                scrobbleCount: self?.viewModel.scrobbleCount(for: track),
                newMix: newMix,
                downloaded: downloaded
            ) ?? []
            cell.contentView.alpha = track.isUnavailableOffline ? 0.45 : 1
            cell.accessibilityLabel = TrackVersionCopy.accessibilityLabel(
                "\(track.title), \(track.artist)", newMix: newMix, downloaded: downloaded
            )
        }

        let artistRegistration = UICollectionView.CellRegistration<ListArtworkCell, ArtistItem> { [weak self] cell, _, artist in
            var content = UIListContentConfiguration.subtitleCell()
            content.text = artist.name
            content.secondaryText = artist.albumCount > 0
                ? String(localized: "\(artist.albumCount) albums")
                : String(localized: "Appears on \(artist.appearanceCount) albums")
            content.secondaryTextProperties.color = .flaccySecondaryLabel
            content.imageProperties.cornerRadius = 22
            content.imageProperties.maximumSize = CGSize(width: 44, height: 44)
            content.imageProperties.reservedLayoutSize = CGSize(width: 44, height: 44)

            let firstAlbum = self?.viewModel.firstAlbum(forArtist: artist.name)
            let cachedArt: UIImage? = firstAlbum.flatMap { AlbumArtworkCache.shared.thumbnail(forAlbum: $0.title, artist: $0.artist) }

            if let cachedArt {
                content.image = cachedArt
                cell.currentArtworkKey = nil
            } else {
                content.image = UIImage(systemName: "person.crop.circle.fill")
                content.imageProperties.tintColor = .flaccyTertiaryLabel
                if let firstAlbum {
                    let artKey = "\(firstAlbum.title)|\(firstAlbum.artist)|\(artist.name)"
                    cell.currentArtworkKey = artKey
                    AlbumArtworkCache.shared.loadThumbnail(forAlbum: firstAlbum.title, artist: firstAlbum.artist) { [weak cell] image in
                        guard let cell, cell.currentArtworkKey == artKey, let image,
                              var updated = cell.contentConfiguration as? UIListContentConfiguration else { return }
                        updated.image = image
                        updated.imageProperties.tintColor = nil
                        cell.contentConfiguration = updated
                    }
                } else {
                    cell.currentArtworkKey = nil
                }
            }
            cell.contentConfiguration = content
            cell.accessories = [.disclosureIndicator()]
        }

        let genreRegistration = UICollectionView.CellRegistration<PlaylistListCell, GenreItem> { cell, _, genre in
            var content = UIListContentConfiguration.subtitleCell()
            content.text = genre.name
            content.secondaryText = GenreCopy.size(albums: genre.albumCount, songs: genre.songCount)
            content.secondaryTextProperties.color = .flaccySecondaryLabel
            cell.contentConfiguration = content
            let thumbnail = UICellAccessory.CustomViewConfiguration(
                customView: cell.thumbnail,
                placement: .leading(),
                reservedLayoutWidth: .custom(PlaylistThumbnailView.side.width),
                maintainsFixedSize: true
            )
            cell.accessories = [.customView(configuration: thumbnail), .disclosureIndicator()]
            cell.accessibilityIdentifier = "library.genre.\(genre.key)"
            cell.thumbnail.loadAlbum(genre.covers.map { (title: $0.title, artist: $0.artist) })
        }

        let playlistRegistration = UICollectionView.CellRegistration<PlaylistListCell, PlaylistItem> { [weak self] cell, _, playlist in
            var content = UIListContentConfiguration.subtitleCell()
            content.text = playlist.name
            content.secondaryText = PlaylistCopy.summary(songs: playlist.trackCount, seconds: playlist.seconds, missing: 0)
            content.secondaryTextProperties.color = .flaccySecondaryLabel
            cell.contentConfiguration = content
            let thumbnail = UICellAccessory.CustomViewConfiguration(
                customView: cell.thumbnail,
                placement: .leading(),
                reservedLayoutWidth: .custom(PlaylistThumbnailView.side.width),
                maintainsFixedSize: true
            )
            cell.accessories = [.customView(configuration: thumbnail), .disclosureIndicator()]
            if let index = self?.playlistAlbumIndex {
                cell.thumbnail.load(playlistId: playlist.id, index: index)
            }
        }

        let smartRegistration = UICollectionView.CellRegistration<PlaylistListCell, SmartPlaylistItem> { cell, _, playlist in
            var content = UIListContentConfiguration.subtitleCell()
            content.text = playlist.name
            content.secondaryText = SmartPlaylistCopy.rowSummary(songs: playlist.songCount, seconds: playlist.seconds)
            content.secondaryTextProperties.color = .flaccySecondaryLabel
            cell.contentConfiguration = content
            let thumbnail = UICellAccessory.CustomViewConfiguration(
                customView: cell.thumbnail,
                placement: .leading(),
                reservedLayoutWidth: .custom(PlaylistThumbnailView.side.width),
                maintainsFixedSize: true
            )
            let gear = UIImageView(image: UIImage(systemName: "gearshape.fill"))
            gear.tintColor = .flaccySecondaryLabel
            gear.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote)
            gear.accessibilityLabel = SmartPlaylistCopy.smartPlaylist
            cell.accessories = [
                .customView(configuration: thumbnail),
                .customView(configuration: .init(customView: gear, placement: .trailing())),
                .disclosureIndicator(),
            ]
            cell.accessibilityIdentifier = "library.smartPlaylist.\(playlist.id)"
            cell.thumbnail.loadAlbum(playlist.covers.map { (title: $0.title, artist: $0.artist) })
        }

        let suggestedRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, SuggestedPlaylist> { cell, _, suggestion in
            var content = UIListContentConfiguration.subtitleCell()
            content.text = suggestion.title
            content.secondaryText = String(localized: "\(suggestion.subtitle) · \(suggestion.tracks.count) songs")
            content.secondaryTextProperties.color = .flaccySecondaryLabel
            content.image = UIImage(systemName: suggestion.systemImage)
            content.imageProperties.tintColor = .tintColor
            content.imageProperties.maximumSize = CGSize(width: 44, height: 44)
            content.imageProperties.reservedLayoutSize = CGSize(width: 44, height: 44)
            cell.contentConfiguration = content
            let play = UIImageView(image: UIImage(
                systemName: "play.circle.fill",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)
            ))
            play.tintColor = .tintColor
            cell.accessories = [.customView(configuration: .init(customView: play, placement: .trailing()))]
        }

        let chartsRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, Int> { cell, _, _ in
            var content = UIListContentConfiguration.subtitleCell()
            content.text = String(localized: "Recap")
            content.secondaryText = String(localized: "Your listening stats")
            content.secondaryTextProperties.color = .flaccySecondaryLabel
            content.image = UIImage(systemName: "chart.bar.fill")
            content.imageProperties.tintColor = .systemPink
            content.imageProperties.maximumSize = CGSize(width: 44, height: 44)
            content.imageProperties.reservedLayoutSize = CGSize(width: 44, height: 44)
            cell.contentConfiguration = content
            cell.accessories = [.disclosureIndicator()]
            cell.accessibilityIdentifier = "library.playlists.recap"
        }

        let wantlistRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, Int> { cell, _, _ in
            var content = UIListContentConfiguration.subtitleCell()
            content.text = String(localized: "Wantlist")
            let unseen = WantlistService.shared.unseenCount()
            content.secondaryText = unseen > 0
                ? String(localized: "\(unseen) new suggestions")
                : String(localized: "Music to get & discoveries")
            content.secondaryTextProperties.color = unseen > 0 ? .systemTeal : .flaccySecondaryLabel
            content.image = UIImage(systemName: "sparkle.magnifyingglass")
            content.imageProperties.tintColor = .systemTeal
            content.imageProperties.maximumSize = CGSize(width: 44, height: 44)
            content.imageProperties.reservedLayoutSize = CGSize(width: 44, height: 44)
            cell.contentConfiguration = content
            cell.accessories = [.disclosureIndicator()]
        }

        let headerRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { supplementaryView, _, _ in
            var config = UIListContentConfiguration.header()
            config.text = String(localized: "Recently Played")
            config.textProperties.font = .scaled(.footnote, size: 13, weight: .semibold)
            config.textProperties.color = .flaccySecondaryLabel
            supplementaryView.contentConfiguration = config
        }

        let songRegistration = UICollectionView.CellRegistration<ListArtworkCell, Track> { [weak self] cell, _, track in
            self?.configureArtworkRow(
                cell: cell, title: track.title, subtitle: "\(track.artist) · \(track.albumTitle)",
                albumTitle: track.albumTitle, artist: track.artist, cornerRadius: 4
            )
            let downloaded = track.isDownloadedRemote
            cell.accessories = self?.badgeAccessories(
                qualityTrack: track, loved: LovedTracksService.shared.isLoved(track: track),
                scrobbleCount: self?.viewModel.scrobbleCount(for: track),
                downloaded: downloaded
            ) ?? []
            cell.contentView.alpha = track.isUnavailableOffline ? 0.45 : 1
            cell.accessibilityLabel = TrackVersionCopy.accessibilityLabel(
                "\(track.title), \(track.artist)", newMix: false, downloaded: downloaded
            )
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) {
            [weak self] collectionView, indexPath, item in
            let mode = self?.viewModel.layoutMode ?? .grid
            let albumsMode = self?.viewModel.albumsLayoutMode ?? .grid
            switch item {
            case .recentAlbum(let album):
                return collectionView.dequeueConfiguredReusableCell(
                    using: albumGridRegistration, for: indexPath, item: album
                )
            case .album(let album):
                switch albumsMode {
                case .wall:
                    return collectionView.dequeueConfiguredReusableCell(using: albumWallRegistration, for: indexPath, item: album)
                case .grid, .carousel:
                    return collectionView.dequeueConfiguredReusableCell(using: albumGridRegistration, for: indexPath, item: album)
                case .list:
                    return collectionView.dequeueConfiguredReusableCell(using: albumListRegistration, for: indexPath, item: album)
                case .compact:
                    return collectionView.dequeueConfiguredReusableCell(using: albumCompactRegistration, for: indexPath, item: album)
                }
            case .song(let track):
                switch mode {
                case .grid, .wall, .carousel:
                    return collectionView.dequeueConfiguredReusableCell(using: songGridRegistration, for: indexPath, item: track)
                case .list:
                    return collectionView.dequeueConfiguredReusableCell(using: songRegistration, for: indexPath, item: track)
                case .compact:
                    return collectionView.dequeueConfiguredReusableCell(using: songCompactRegistration, for: indexPath, item: track)
                }
            case .artist(let artist):
                return collectionView.dequeueConfiguredReusableCell(
                    using: artistRegistration, for: indexPath, item: artist
                )
            case .genre(let genre):
                return collectionView.dequeueConfiguredReusableCell(
                    using: genreRegistration, for: indexPath, item: genre
                )
            case .playlist(let playlist):
                return collectionView.dequeueConfiguredReusableCell(
                    using: playlistRegistration, for: indexPath, item: playlist
                )
            case .smartPlaylist(let playlist):
                return collectionView.dequeueConfiguredReusableCell(
                    using: smartRegistration, for: indexPath, item: playlist
                )
            case .suggestedPlaylist(let suggestion):
                return collectionView.dequeueConfiguredReusableCell(
                    using: suggestedRegistration, for: indexPath, item: suggestion
                )
            case .charts:
                return collectionView.dequeueConfiguredReusableCell(
                    using: chartsRegistration, for: indexPath, item: 0
                )
            case .wantlist:
                return collectionView.dequeueConfiguredReusableCell(
                    using: wantlistRegistration, for: indexPath, item: 0
                )
            }
        }

        collectionView.register(
            PlaylistFolderHeaderView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: PlaylistFolderHeaderView.reuseIdentifier
        )
        dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
            guard let self else { return nil }
            if self.viewModel.currentSegment == .playlists {
                return self.playlistFolderHeader(collectionView, kind: kind, indexPath: indexPath)
            }
            return collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
        }
    }

    func playlistFolderHeader(
        _ collectionView: UICollectionView, kind: String, indexPath: IndexPath
    ) -> UICollectionReusableView? {
        guard let header = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind, withReuseIdentifier: PlaylistFolderHeaderView.reuseIdentifier, for: indexPath
        ) as? PlaylistFolderHeaderView else { return nil }
        let sectionID = dataSource.sectionIdentifier(for: indexPath.section) ?? 0
        guard sectionID != 0, let folder = viewModel.folders.first(where: { $0.id == Int64(sectionID) }),
              let folderID = folder.id else {
            header.configureRoot(title: String(localized: "Unfiled"))
            return header
        }
        header.configureFolder(
            id: folderID,
            name: folder.name,
            count: viewModel.playlistFolderCounts[folderID] ?? 0,
            collapsed: viewModel.isPlaylistFolderCollapsed(folderID),
            onToggle: { [weak self] in
                self?.impactLight.impactOccurred()
                self?.viewModel.togglePlaylistFolderCollapsed(folderID)
            },
            menuProvider: { [weak self] in
                self?.playlistFolderMenu(for: folder) ?? UIMenu(children: [])
            }
        )
        return header
    }

    func playlistFolderMenu(for folder: PlaylistFolderRecord) -> UIMenu {
        guard let folderID = folder.id else { return UIMenu(children: []) }
        return UIMenu(children: [
            UIAction(title: String(localized: "New Playlist"), image: UIImage(systemName: "plus")) { [weak self] _ in
                self?.createPlaylistTapped(inFolder: folderID)
            },
            UIAction(title: String(localized: "Rename Folder"), image: UIImage(systemName: "pencil")) { [weak self] _ in
                guard let self else { return }
                PlaylistCommands.promptRenameFolder(id: folderID, name: folder.name, from: self) { [weak self] in
                    self?.viewModel.refreshPlaylists()
                }
            },
            UIAction(
                title: String(localized: "Delete Folder…"), image: UIImage(systemName: "trash"), attributes: .destructive
            ) { [weak self] _ in
                guard let self else { return }
                PlaylistCommands.confirmDeleteFolder(id: folderID, name: folder.name, from: self) { [weak self] in
                    self?.viewModel.refreshPlaylists()
                }
            },
        ])
    }
}
