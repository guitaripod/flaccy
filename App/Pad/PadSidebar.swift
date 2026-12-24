import FlaccyCore
import GRDB
import MidgarCore
import UIKit

/// The iPad's sidebar: Home, Discover, Recap and Search as on the iPhone, the
/// Library's pivots as one group, every playlist as its own destination, and the
/// Wantlist, Listening Guide and Year in Music under Explore, each named by
/// `FlaccySidebarOutline`, which the iPhone's sidebar lists too. In a window
/// too narrow for a sidebar the same tabs collapse to the iPhone's five, and
/// the Library's segmented picker takes the pivots back.
final class PadSidebar: NSObject {

    enum Identifier {
        static let libraryGroup = "library"
        static let playlistsGroup = "playlists"
        static let exploreGroup = "explore"
        static let wantlist = "explore.wantlist"
        static let listeningGuide = "explore.listeningGuide"
        static let playlistPrefix = "playlist."

        static func pivot(_ segment: LibraryViewModel.Segment) -> String {
            "library.\(segment.identifier)"
        }

        static func playlist(_ id: Int64) -> String {
            playlistPrefix + String(id)
        }
    }

    let libraryGroup: UITabGroup
    let playlistsGroup: UITabGroup
    let exploreGroup: UITabGroup
    let playlistsNavigation = UINavigationController()
    let exploreNavigation = UINavigationController()

    private weak var tabs: AppTabBarController?
    private var playlistObservation: AnyDatabaseCancellable?
    private var playlistTabs: [Int64: UITab] = [:]
    private var playlistNames: [Int64: String] = [:]

    /// Called whenever the sidebar starts or stops standing in for the
    /// Library's segmented picker, with true while it does.
    var onShowsPivotsChange: ((Bool) -> Void)?

    /// Called once the sidebar has finished coming out (true) or going away,
    /// with its docked width already applied to the content.
    var onSidebarVisibilityChange: ((Bool) -> Void)?

    init(tabs: AppTabBarController) {
        self.tabs = tabs
        let pivots = FlaccySidebarOutline.pivots.map { place in
            UITab(title: place.title, image: UIImage(systemName: place.symbol), identifier: place.id, viewControllerProvider: nil)
        }
        let library = FlaccySidebarOutline.library
        libraryGroup = UITabGroup(
            title: library.title, image: UIImage(systemName: library.symbol), identifier: library.id, children: pivots
        ) { [library = tabs.library] _ in library }
        libraryGroup.managingNavigationController = tabs.libraryNavigation
        libraryGroup.sidebarAppearance = .rootSection

        let playlists = FlaccySidebarOutline.playlists
        playlistsGroup = UITabGroup(
            title: playlists.title, image: UIImage(systemName: playlists.symbol), identifier: playlists.id, children: []
        ) { _ in SidebarSectionPlaceholder() }
        playlistsGroup.preferredPlacement = .sidebarOnly
        playlistsGroup.sidebarAppearance = .rootSection
        playlistsGroup.managingNavigationController = playlistsNavigation

        let wantlist = FlaccySidebarOutline.wantlist
        let wantlistTab = UITab(title: wantlist.title, image: UIImage(systemName: wantlist.symbol), identifier: wantlist.id) { _ in
            WantlistViewController()
        }
        let guide = FlaccySidebarOutline.listeningGuide
        let guideTab = UITab(title: guide.title, image: UIImage(systemName: guide.symbol), identifier: guide.id) { _ in
            ListeningGuideViewController()
        }
        let explore = FlaccySidebarOutline.explore
        exploreGroup = UITabGroup(
            title: explore.title, image: UIImage(systemName: explore.symbol), identifier: explore.id,
            children: [wantlistTab, guideTab]
        ) { _ in SidebarSectionPlaceholder() }
        exploreGroup.preferredPlacement = .sidebarOnly
        exploreGroup.sidebarAppearance = .rootSection
        exploreGroup.managingNavigationController = exploreNavigation
        super.init()

        playlistsGroup.sidebarActions = playlistActions()
        NotificationCenter.default.addObserver(
            self, selector: #selector(modelRegionDidChange), name: FlaccyModelRegion.didChangeNotification, object: nil
        )
        exploreGroup.sidebarActions = [
            UIAction(title: FlaccySidebarOutline.yearInMusic.title, image: UIImage(systemName: FlaccySidebarOutline.yearInMusic.symbol)) { [weak tabs] _ in
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                tabs?.present(YearInMusicViewController(), animated: true)
            },
        ]
        observePlaylists()
    }

    func pivotTab(for segment: LibraryViewModel.Segment) -> UITab? {
        libraryGroup.tab(forIdentifier: Identifier.pivot(segment))
    }

    /// Keeps the sidebar's selection on the pivot the Library is showing, so a
    /// change made from the segmented picker in a narrow window is still
    /// selected once the sidebar returns.
    func libraryDidSwitch(to segment: LibraryViewModel.Segment) {
        guard let pivot = pivotTab(for: segment), libraryGroup.selectedChild !== pivot else { return }
        libraryGroup.selectedChild = pivot
    }

    /// Whether the window has room for a sidebar at all, shown or not.
    var sidebarIsAvailable: Bool {
        guard let tabs, tabs.mode == .tabSidebar else { return false }
        if #available(iOS 27.0, *) {
            return tabs.sidebar.isAvailable
        }
        return tabs.traitCollection.horizontalSizeClass == .regular
    }

    /// Whether the sidebar is on screen, so the Library's pivots live there
    /// rather than in its own segmented picker.
    var showsPivots: Bool {
        guard let tabs else { return false }
        return sidebarIsAvailable && !tabs.sidebar.isHidden
    }

    /// Whether the tabs lie across the top of the window, where the open one already says which page it is.
    var tabsLieAcrossTheTop: Bool {
        guard let tabs else { return false }
        return sidebarIsAvailable && tabs.sidebar.isHidden
    }

    func notifyPivotPlacement() {
        fitSectionsToSidebar()
        onShowsPivotsChange?(showsPivots)
    }

    private var primaryTabs: [UITab] = []
    private var displayedPivot: String?

    /// The tabs the window always has, in tab bar order; the sidebar adds the
    /// Playlists and Explore sections after them.
    func setPrimaryTabs(_ primary: [UITab]) {
        primaryTabs = primary
    }

    /// A compact window has no sidebar, and its tab bar would otherwise list
    /// the sidebar-only sections as tabs of their own and push Search behind
    /// More, whatever their placement says; there the tabs are the iPhone's
    /// five, and a destination inside a section hands over to the Library.
    private func fitSectionsToSidebar() {
        guard let tabs, !primaryTabs.isEmpty else { return }
        let compact = !sidebarIsAvailable
        let wanted = compact ? primaryTabs : primaryTabs + [playlistsGroup, exploreGroup]
        guard tabs.tabs.map(\.identifier) != wanted.map(\.identifier) else { return }
        let selectedID = tabs.selectedTab.map { $0.parent?.identifier ?? $0.identifier }
        tabs.setTabs(wanted, animated: false)
        if compact, selectedID == Identifier.playlistsGroup {
            tabs.showLibrary(.playlists)
        } else if compact, selectedID == Identifier.exploreGroup {
            tabs.showLibrary(tabs.library.viewModel.currentSegment)
        }
        MidgarLog.debug("Tabs for a \(compact ? "compact window" : "window with a sidebar"): \(wanted.count)", category: .ui)
    }

    private func observePlaylists() {
        playlistObservation = DatabaseManager.shared.observePlaylists { [weak self] playlists in
            self?.applyPlaylists(playlists)
        }
    }

    /// Rebuilds the Playlists section from the database, reusing each existing
    /// tab so an open playlist keeps its screen and scroll position through a
    /// rename or an unrelated change.
    private func applyPlaylists(_ playlists: [PlaylistRecord]) {
        var children: [UITab] = []
        var kept: [Int64: UITab] = [:]
        for playlist in playlists {
            guard let id = playlist.id else { continue }
            let tab = playlistTabs[id] ?? makePlaylistTab(id: id, name: playlist.name)
            if tab.title != playlist.name {
                tab.title = playlist.name
                (tab.viewController as? PlaylistDetailViewController)?.showRenamed(playlist.name)
            }
            playlistNames[id] = playlist.name
            kept[id] = tab
            children.append(tab)
        }
        playlistTabs = kept
        playlistNames = playlistNames.filter { kept[$0.key] != nil }
        guard children.map(\.identifier) != playlistsGroup.children.map(\.identifier) else { return }
        playlistsGroup.children = children
        MidgarLog.debug("Sidebar playlists: \(children.count)", category: .ui)
    }

    private func makePlaylistTab(id: Int64, name: String) -> UITab {
        let place = FlaccySidebarOutline.playlist(id, named: name)
        return UITab(title: place.title, image: UIImage(systemName: place.symbol), identifier: place.id) { [weak self] _ in
            PlaylistDetailViewController(playlistId: id, playlistName: self?.playlistNames[id] ?? name)
        }
    }

    func playlistID(for tab: UITab) -> Int64? {
        guard tab.identifier.hasPrefix(Identifier.playlistPrefix) else { return nil }
        return Int64(tab.identifier.dropFirst(Identifier.playlistPrefix.count))
    }

    /// The ways to start a playlist, Make a Playlist only where the model features work.
    private func playlistActions() -> [UIAction] {
        var actions = [
            UIAction(title: String(localized: "New Playlist"), image: UIImage(systemName: "plus")) { [weak self] _ in
                self?.createPlaylist()
            },
            UIAction(title: SmartPlaylistCopy.newSmartPlaylistMenu, image: UIImage(systemName: "gearshape")) { [weak self] _ in
                guard let tabs = self?.tabs else { return }
                tabs.library.createSmartPlaylistTapped(presentingFrom: tabs)
            },
        ]
        if FlaccyModelRegion.modelsAvailable {
            actions.append(UIAction(title: PlaylistMakerCopy.menuTitle, image: UIImage(systemName: "sparkles")) { [weak self] _ in
                guard let tabs = self?.tabs else { return }
                tabs.library.makePlaylistTapped(presentingFrom: tabs)
            })
        }
        actions.append(UIAction(title: PlaylistImportCopy.menuTitle, image: UIImage(systemName: "square.and.arrow.down")) { [weak self] _ in
            guard let tabs = self?.tabs else { return }
            tabs.library.importPlaylistTapped(presentingFrom: tabs)
        })
        return actions
    }

    @objc private func modelRegionDidChange() {
        playlistsGroup.sidebarActions = playlistActions()
    }

    private func createPlaylist() {
        guard let tabs else { return }
        tabs.library.createPlaylistTapped(presentingFrom: tabs)
    }
}

extension PadSidebar: UITabBarControllerDelegate {

    func tabBarController(_ tabBarController: UITabBarController, didSelectTab selectedTab: UITab, previousTab: UITab?) {
        guard let tabs else { return }
        if let segment = LibraryViewModel.Segment.allCases.first(where: { Identifier.pivot($0) == selectedTab.identifier }),
           tabs.library.viewModel.currentSegment != segment {
            tabs.library.select(segment: segment)
        }
    }

    func tabBarController(
        _ tabBarController: UITabBarController, tab: UITab, operationForAcceptingItemsFrom dropSession: UIDropSession
    ) -> UIDropOperation {
        playlistID(for: tab) != nil && TrackDrag.carriesTracks(dropSession) ? .copy : .cancel
    }

    /// Songs dropped on a playlist in the sidebar join the end of it.
    func tabBarController(_ tabBarController: UITabBarController, tab: UITab, acceptItemsFrom dropSession: UIDropSession) {
        guard let id = playlistID(for: tab) else { return }
        TrackDrag.add(TrackDrag.tracks(in: dropSession), toPlaylist: id, named: tab.title, in: tabs?.view)
    }

    func tabBarController(
        _ tabBarController: UITabBarController,
        displayedViewControllersFor tab: UITab,
        proposedViewControllers: [UIViewController]
    ) -> [UIViewController] {
        let contribution = stackContribution(of: tab) ?? proposedViewControllers
        if tab.parent === libraryGroup { displayedPivot = tab.identifier }
        return contribution
    }

    /// What a tab adds to its group's navigation stack. UIKit builds a group's
    /// stack by asking the group and then its selected child, and joins their
    /// answers; iPadOS 18 joins them as they come, so a controller named twice
    /// raises "All view controllers in a navigation controller must be
    /// distinct" (iPadOS 27 drops the repeat). The Library group therefore
    /// gives the Library's root, and its selected pivot only the pages pushed
    /// above it. The four pivots are one Library screen showing different
    /// segments, and UIKit asks again for the pivot already showing whenever
    /// the window crosses between a sidebar and a tab bar (a Split View divider
    /// dragged, a window resized): that pivot keeps the pages on screen, so an
    /// open album, artist or playlist stays, and a different pivot starts from
    /// the root. Nil leaves UIKit's own proposal.
    func stackContribution(of tab: UITab) -> [UIViewController]? {
        guard let tabs else { return nil }
        if tab === libraryGroup {
            let pivot = libraryGroup.selectedChild == nil ? displayedPivot : nil
            return [tabs.library] + libraryPages(keptFor: pivot)
        }
        if tab.parent === libraryGroup { return libraryPages(keptFor: tab.identifier) }
        if tab === playlistsGroup || tab === exploreGroup { return [] }
        if tab.parent === playlistsGroup || tab.parent === exploreGroup, let controller = tab.viewController {
            return [controller]
        }
        return nil
    }

    private func libraryPages(keptFor pivot: String?) -> [UIViewController] {
        guard let tabs, let pivot, pivot == displayedPivot else { return [] }
        let stack = tabs.libraryNavigation.viewControllers
        guard stack.first === tabs.library else { return [] }
        return Array(stack.dropFirst())
    }
}

extension PadSidebar: UITabBarController.Sidebar.Delegate {

    func tabBarController(
        _ tabBarController: UITabBarController,
        sidebarVisibilityWillChange sidebar: UITabBarController.Sidebar,
        animator: any UITabBarController.Sidebar.Animating
    ) {
        animator.addAnimations { [weak self] in
            self?.notifyPivotPlacement()
            self?.tabs?.dressBars()
        }
        animator.addCompletion { [weak self] in
            self?.notifyPivotPlacement()
            self?.tabs?.dressBars()
            self?.onSidebarVisibilityChange?(!sidebar.isHidden)
        }
    }

    @available(iOS 27.0, *)
    func tabBarController(_ tabBarController: UITabBarController, sidebarAvailabilityDidChange sidebar: UITabBarController.Sidebar) {
        notifyPivotPlacement()
    }
}

/// UIKit requires every root tab to own a view controller, even a section that
/// lives only in the sidebar and is never itself a destination; this is the one
/// those sections hand over, and nothing ever shows it.
private final class SidebarSectionPlaceholder: UIViewController {}

extension LibraryViewModel.Segment {

    /// The segment's name in tab identifiers, which never changes even when the
    /// case order does.
    var identifier: String {
        switch self {
        case .albums: "albums"
        case .songs: "songs"
        case .artists: "artists"
        case .genres: "genres"
        case .playlists: "playlists"
        }
    }

    var title: String {
        switch self {
        case .albums: String(localized: "Albums")
        case .songs: String(localized: "Songs")
        case .artists: String(localized: "Artists")
        case .genres: GenreCopy.genres
        case .playlists: String(localized: "Playlists")
        }
    }

    var symbolName: String {
        switch self {
        case .albums: "square.grid.2x2"
        case .songs: "music.note"
        case .artists: "music.microphone"
        case .genres: "guitars"
        case .playlists: "music.note.list"
        }
    }
}
