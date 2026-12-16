import Combine
import MidgarCore
import FlaccyCore
import UIKit
import UniformTypeIdentifiers

extension LibraryViewController {

    func updateRightBarButton(for segment: LibraryViewModel.Segment) {
        if showsVerticalBar {
            navigationItem.rightBarButtonItems = [verticalActionsButton(for: segment)]
            return
        }
        switch segment {
        case .albums:
            navigationItem.rightBarButtonItems = [
                sortButton(menu: albumSortMenu()),
                layoutToggleButton(),
            ]
        case .songs:
            let range = UIBarButtonItem(image: UIImage(systemName: "calendar"), menu: scrobbleRangeMenu())
            range.accessibilityLabel = String(localized: "Play history range")
            navigationItem.rightBarButtonItems = [
                sortButton(menu: songSortMenu()),
                range,
                layoutToggleButton(),
            ]
        case .artists:
            navigationItem.rightBarButtonItems = [sortButton(menu: artistSortMenu())]
        case .genres:
            navigationItem.rightBarButtonItems = [sortButton(menu: genreSortMenu())]
        case .playlists:
            let add = UIBarButtonItem(systemItem: .add, menu: UIMenu(children: [
                UIAction(title: String(localized: "New Playlist"), image: UIImage(systemName: "plus")) { [weak self] _ in
                    self?.createPlaylistTapped()
                },
                UIAction(title: String(localized: "New Folder"), image: UIImage(systemName: "folder.badge.plus")) { [weak self] _ in
                    guard let self else { return }
                    PlaylistCommands.promptNewFolder(from: self) { [weak self] _ in
                        self?.viewModel.refreshPlaylists()
                    }
                },
                UIAction(title: SmartPlaylistCopy.newSmartPlaylistMenu, image: UIImage(systemName: "gearshape")) { [weak self] _ in
                    self?.createSmartPlaylistTapped()
                },
                UIDeferredMenuElement.uncached { [weak self] completion in
                    guard FlaccyModelRegion.modelsAvailable else { return completion([]) }
                    completion([
                        UIAction(title: PlaylistMakerCopy.menuTitle, image: UIImage(systemName: "sparkles")) { _ in
                            self?.makePlaylistTapped()
                        },
                    ])
                },
            ]))
            add.accessibilityIdentifier = "library.addPlaylist"
            navigationItem.rightBarButtonItems = [add]
        }
    }

    func sortButton(menu: UIMenu) -> UIBarButtonItem {
        let item = UIBarButtonItem(image: UIImage(systemName: "arrow.up.arrow.down"), menu: menu)
        item.accessibilityIdentifier = "library.sort"
        return item
    }

    /// One button where the bar runs down a side edge: the sort, the look and
    /// the play-history range as submenus of the one menu the bar has room for
    /// at its top, so the screen's own action keeps the foot.
    func verticalActionsButton(for segment: LibraryViewModel.Segment) -> UIBarButtonItem {
        var children: [UIMenuElement] = []
        switch segment {
        case .albums:
            children = [albumSortMenu(), layoutAction()]
        case .songs:
            children = [songSortMenu(), scrobbleRangeMenu(), layoutAction()]
        case .artists:
            children = [artistSortMenu()]
        case .genres:
            children = [genreSortMenu()]
        case .playlists:
            children = [addPlaylistMenu()]
        }
        let item = UIBarButtonItem(
            image: UIImage(systemName: "slider.horizontal.3"),
            menu: UIMenu(title: "", children: children)
        )
        item.accessibilityLabel = String(localized: "Sort and Layout")
        item.accessibilityIdentifier = "library.actions"
        return item
    }

    /// The look the cover wall switches to next, named as the mode it is now.
    func layoutAction() -> UIAction {
        UIAction(
            title: viewModel.currentLayoutMode.displayName,
            image: UIImage(systemName: viewModel.currentLayoutMode.icon)
        ) { [weak self] _ in
            self?.toggleLayoutMode()
        }
    }

    /// The ways to start a playlist, as one menu the vertical bar has room for.
    func addPlaylistMenu() -> UIMenu {
        UIMenu(title: "", children: [
            UIAction(title: String(localized: "New Playlist"), image: UIImage(systemName: "plus")) { [weak self] _ in
                self?.createPlaylistTapped()
            },
            UIAction(title: String(localized: "New Folder"), image: UIImage(systemName: "folder.badge.plus")) { [weak self] _ in
                guard let self else { return }
                PlaylistCommands.promptNewFolder(from: self) { [weak self] _ in
                    self?.viewModel.refreshPlaylists()
                }
            },
            UIAction(title: SmartPlaylistCopy.newSmartPlaylistMenu, image: UIImage(systemName: "gearshape")) { [weak self] _ in
                self?.createSmartPlaylistTapped()
            },
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard FlaccyModelRegion.modelsAvailable else { return completion([]) }
                completion([
                    UIAction(title: PlaylistMakerCopy.menuTitle, image: UIImage(systemName: "sparkles")) { _ in
                        self?.makePlaylistTapped()
                    },
                ])
            },
        ])
    }

    func layoutToggleButton() -> UIBarButtonItem {
        let item = UIBarButtonItem(
            image: UIImage(systemName: viewModel.currentLayoutMode.icon),
            primaryAction: UIAction { [weak self] _ in self?.toggleLayoutMode() }
        )
        item.accessibilityLabel = viewModel.currentLayoutMode.accessibilityLabel
        item.accessibilityIdentifier = viewModel.currentLayoutMode.accessibilityIdentifier
        return item
    }

    func toggleLayoutMode() {
        selectionFeedback.selectionChanged()
        viewModel.cycleLayoutMode()
        updateRightBarButton(for: viewModel.currentSegment)
        applyLayoutAndSnapshot(crossfade: true)
    }

    /// Lays the library out again when the look changed: Albums may have a new
    /// view, and every row draws its cover in the theme's shape.
    func observeTheme() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(themeDidChange), name: AppTheme.didChange, object: nil
        )
    }

    @objc func themeDidChange() {
        guard isViewLoaded else { return }
        updateRightBarButton(for: viewModel.currentSegment)
        applyLayoutAndSnapshot(crossfade: false)
    }

    func albumSortMenu() -> UIMenu {
        let actions = LibraryViewModel.AlbumSort.allCases.map { sort -> UIAction in
            let action = UIAction(
                title: sort.displayName,
                image: UIImage(systemName: sort.icon),
                state: viewModel.albumSort == sort ? .on : .off
            ) { [weak self] _ in
                self?.impactLight.impactOccurred()
                self?.viewModel.setAlbumSort(sort)
                self?.updateRightBarButton(for: .albums)
                self?.updateSectionIndex()
                self?.scrollToTopForSortChange()
            }
            action.accessibilityIdentifier = "sort.option.\(sort.rawValue)"
            return action
        }
        return UIMenu(title: String(localized: "Sort By"), image: UIImage(systemName: "arrow.up.arrow.down"), children: actions)
    }

    func songSortMenu() -> UIMenu {
        let actions = LibraryViewModel.SongSort.allCases
            .map { sort -> UIAction in
                let action = UIAction(
                    title: sort.displayName,
                    image: UIImage(systemName: sort.icon),
                    state: viewModel.songSort == sort ? .on : .off
                ) { [weak self] _ in
                    self?.impactLight.impactOccurred()
                    self?.viewModel.setSongSort(sort)
                    self?.updateRightBarButton(for: .songs)
                    self?.updateSectionIndex()
                    self?.scrollToTopForSortChange()
                }
                action.accessibilityIdentifier = "sort.option.\(sort.rawValue)"
                return action
            }
        let sortMenu = UIMenu(title: String(localized: "Sort By"), image: UIImage(systemName: "arrow.up.arrow.down"), children: actions)
        let hideDuplicates = UIAction(
            title: LibraryOrganizeCopy.cleanLibraryTitle,
            image: UIImage(systemName: "sparkles"),
            state: CleanLibrarySetting.isEnabled ? .on : .off
        ) { [weak self] _ in
            self?.impactLight.impactOccurred()
            CleanLibrarySetting.set(!CleanLibrarySetting.isEnabled)
            self?.updateRightBarButton(for: .songs)
        }
        return UIMenu(children: [sortMenu, UIMenu(options: .displayInline, children: [hideDuplicates])])
    }

    func scrollToTopForSortChange() {
        collectionView.setContentOffset(
            CGPoint(x: 0, y: -collectionView.adjustedContentInset.top),
            animated: false
        )
    }

    func scrobbleRangeMenu() -> UIMenu {
        let actions = ChartPeriod.allCases.map { period in
            UIAction(
                title: period.displayName,
                state: viewModel.scrobbleRange == period ? .on : .off
            ) { [weak self] _ in
                self?.impactLight.impactOccurred()
                self?.viewModel.setScrobbleRange(period)
                self?.updateRightBarButton(for: .songs)
            }
        }
        return UIMenu(
            title: String(localized: "Plays From"),
            image: UIImage(systemName: "calendar"),
            children: actions
        )
    }

    func artistSortMenu() -> UIMenu {
        let actions = LibraryViewModel.ArtistSort.allCases.map { sort -> UIAction in
            let action = UIAction(
                title: sort.displayName,
                image: UIImage(systemName: sort.icon),
                state: viewModel.artistSort == sort ? .on : .off
            ) { [weak self] _ in
                self?.impactLight.impactOccurred()
                self?.viewModel.setArtistSort(sort)
                self?.updateRightBarButton(for: .artists)
                self?.updateSectionIndex()
                self?.scrollToTopForSortChange()
            }
            action.accessibilityIdentifier = "sort.option.\(sort.rawValue)"
            return action
        }
        return UIMenu(title: String(localized: "Sort By"), image: UIImage(systemName: "arrow.up.arrow.down"), children: actions)
    }

    func genreSortMenu() -> UIMenu {
        let actions = LibraryViewModel.GenreSort.allCases.map { sort -> UIAction in
            let action = UIAction(
                title: sort.displayName,
                image: UIImage(systemName: sort.icon),
                state: viewModel.genreSort == sort ? .on : .off
            ) { [weak self] _ in
                self?.impactLight.impactOccurred()
                self?.viewModel.setGenreSort(sort)
                self?.updateRightBarButton(for: .genres)
                self?.updateSectionIndex()
                self?.scrollToTopForSortChange()
            }
            action.accessibilityIdentifier = "sort.option.genre.\(sort.rawValue)"
            return action
        }
        return UIMenu(title: String(localized: "Sort By"), image: UIImage(systemName: "arrow.up.arrow.down"), children: actions)
    }
}
