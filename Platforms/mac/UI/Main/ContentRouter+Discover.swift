import AppKit
import FlaccyCore

/// Discover in the window: its own section, and its pages for whoever names an album the library need not have.
extension ContentRouter {

    func makeDiscover() -> ContentStackController {
        weak var made: ContentStackController?
        let stack = ContentStackController(root: MacDiscoverViewController(pages: discoverPages { made }))
        made = stack
        return stack
    }

    /// The library's own pages of an artist and an album, for Discover to open on the stack it stands on.
    func discoverPages(on stack: @escaping () -> ContentStackController?) -> MacDiscoverPages {
        MacDiscoverPages(
            artist: { [weak self] name, id in stack().flatMap { self?.makeArtistDetail(name, mbid: id, in: $0) } },
            album: { [weak self] album in stack().flatMap { self?.makeAlbumDetail(album, in: $0) } }
        )
    }

    @objc func handleRevealInDiscover(_ notification: Notification) {
        guard let place = notification.userInfo?[LibraryNavigator.Key.discovered] as? LibraryNavigator.Discovered else { return }
        switchTo(.discover)
        guard let stack = sectionControllers[.discover] as? ContentStackController else { return }
        LibrarySearchState.requestClear()
        stack.popToRoot()
        let pages = discoverPages { [weak stack] in stack }
        switch place {
        case .album(let album): stack.push(MacDiscoverAlbumViewController(album, pages: pages))
        case .wall(let wall): stack.push(MacDiscoverWallViewController(wall, family: nil, pages: pages))
        }
    }
}
