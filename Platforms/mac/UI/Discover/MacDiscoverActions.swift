import AppKit
import FlaccyCore

/// The library's pages that Discover opens on the Mac, as the router makes them for the stack they are pushed on. There
/// are none once that stack is gone.
struct MacDiscoverPages {
    /// An artist's page, by name and by their MusicBrainz id when it is known.
    let artist: (_ name: String, _ id: String?) -> NSViewController?
    /// The library's own page of an album.
    let album: (Album) -> NSViewController?
}

/// What every screen of Discover on the Mac does with an album: `DiscoverDeeds` with its pages, its popovers and its menus.
final class MacDiscoverActions: MacDiscoverShelfDelegate {

    private weak var host: NSViewController?
    /// The pages opened on the stack the screen stands on; `nil` for one that stands on none, like Home, from which each page
    /// opens in the section it belongs to.
    private let pages: MacDiscoverPages?
    private let store: DiscoverStore
    private let deeds: DiscoverDeeds
    /// The chip that is on, which the walls opened from here begin with.
    var family: Discover.Family?
    /// Called before a page opens, for a search to remember what it was asked.
    var onOpen: (() -> Void)?

    init(host: NSViewController, pages: MacDiscoverPages?, store: DiscoverStore = .shared) {
        self.host = host
        self.pages = pages
        self.store = store
        deeds = DiscoverDeeds(store: store)
        deeds.say = { [weak host] words, isDone in
            MacToast.show(words, style: isDone ? .success : .info, in: host?.view.window)
        }
        deeds.offerBack = { [weak host] words, takeBack in
            MacToast.showAction(words, actionTitle: String(localized: "Undo"), in: host?.view.window) { takeBack() }
        }
    }

    private var world: Discover.World? { store.edition?.world }

    /// The stack the page stands on, however deep in it the page is.
    private var stack: ContentStackController? {
        var parent = host
        while let current = parent {
            if let stack = current as? ContentStackController { return stack }
            parent = current.parent
        }
        return nil
    }

    private func push(_ page: NSViewController?) {
        guard let page else { return }
        onOpen?()
        stack?.push(page)
    }

    func open(_ album: Int) {
        world.map { open($0.album(album)) }
    }

    func open(_ album: Discover.Album) {
        guard let pages else { return LibraryNavigator.reveal(.album(album)) }
        push(MacDiscoverAlbumViewController(album, pages: pages))
    }

    func open(_ wall: DiscoverWall) {
        guard let pages else { return LibraryNavigator.reveal(.wall(wall)) }
        push(MacDiscoverWallViewController(wall, family: family, pages: pages))
    }

    func openArtist(_ name: String, id: String?) {
        guard let pages else { return LibraryNavigator.revealArtist(name, mbid: id) }
        push(pages.artist(name, id))
    }

    private func openShelved(_ album: Album) {
        guard let pages else { return LibraryNavigator.revealAlbum(title: album.title, artist: album.artist) }
        push(pages.album(album))
    }

    func openArtist(of album: Discover.Album) {
        let artist = DiscoverDeeds.artist(of: album, in: world)
        openArtist(artist.name, id: artist.id)
    }

    func pressCorner(of album: Int) {
        guard let world else { return }
        press(world.album(album), at: store.person.place(world, album))
    }

    /// The main button of an album: plays one the library has, and puts any other on the Wantlist or takes it off.
    func press(_ album: Discover.Album, at place: Discover.Place) {
        if place == .owned { deeds.play(album) } else { deeds.want(album, place != .wanted) }
    }

    func hear(_ album: Int) {
        world.map { deeds.hear($0.album(album)) }
    }

    func hear(_ album: Discover.Album) {
        deeds.hear(album)
    }

    func isHeard(_ album: Int) -> Bool {
        world.map { deeds.isHeard($0.album(album)) } ?? false
    }

    func isHeard(_ album: Discover.Album) -> Bool {
        deeds.isHeard(album)
    }

    /// Opens the places that sell or give the album, over the button that asked.
    func get(_ album: Discover.Album, from source: NSView) {
        guard source.window != nil else { return }
        FlaccyLifestream.opened(.discoverGetIt)
        MacDiscoverOffersViewController.present(album, at: source)
    }

    func menu(for album: Int, from source: NSView) -> NSMenu? {
        world.map { menu(for: $0.album(album), from: source) }
    }

    /// The menu of an album wherever it stands. `isOnItsPage` leaves out what its page shows as buttons.
    func menu(for album: Discover.Album, from source: NSView, isOnItsPage: Bool = false) -> NSMenu {
        let menu = NSMenu()
        for (place, group) in deeds.menu(for: album, isOnItsPage: isOnItsPage).enumerated() {
            if place > 0 { menu.addItem(.separator()) }
            for deed in group {
                menu.addItem(ClosureMenuItem(title: deed.title, systemImage: deed.symbol) { [weak self, weak source] in
                    guard let source else { return }
                    self?.perform(deed, album, from: source)
                })
            }
        }
        return menu
    }

    private func perform(_ deed: DiscoverDeeds.Deed, _ album: Discover.Album, from source: NSView) {
        switch deed {
        case .play: deeds.play(album)
        case .openShelved: deeds.shelved(album).map(openShelved)
        case .want(let isWanted): deeds.want(album, isWanted)
        case .get: get(album, from: source)
        case .hear: deeds.hear(album)
        case .openArtist: openArtist(of: album)
        case .share: NSSharingServicePicker(items: DiscoverDeeds.shared(album)).show(relativeTo: source.bounds, of: source, preferredEdge: .minY)
        case .dismiss: deeds.dismiss(album)
        }
    }

    func showPlans() {
        PurchaseManager.shared.requestPaywall()
    }

    /// Asks where the person's music is, the same two ways Home does.
    func addMusic(from source: MacHomeInteractiveView) {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: String(localized: "Choose Music Folder\u{2026}"), systemImage: "folder") {
            NSApp.sendAction(#selector(MacAppDelegate.chooseMusicFolder(_:)), to: nil, from: nil)
        })
        menu.addItem(ClosureMenuItem(title: String(localized: "Import Files\u{2026}"), systemImage: "square.and.arrow.down") {
            NSApp.sendAction(#selector(MacAppDelegate.importFiles(_:)), to: nil, from: nil)
        })
        source.popUp(menu)
    }
}
