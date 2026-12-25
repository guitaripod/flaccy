import FlaccyCore
import UIKit

/// What every screen of Discover on the iPhone and the iPad does with an album: `DiscoverDeeds` with its pages, its sheets
/// and what is felt under the finger.
final class DiscoverActions: DiscoverShelfDelegate {

    private weak var host: UIViewController?
    private let store: DiscoverStore
    private let deeds: DiscoverDeeds
    /// The chip that is on, which the walls opened from here begin with.
    var family: Discover.Family?
    /// Called before a page opens, for a search to remember what it was asked.
    var onOpen: (() -> Void)?

    init(host: UIViewController, store: DiscoverStore = .shared) {
        self.host = host
        self.store = store
        deeds = DiscoverDeeds(store: store)
        deeds.say = { [weak host] words, isDone in
            guard let host else { return }
            ToastView.show(words, in: host.view, style: isDone ? .success : .info)
        }
        deeds.offerBack = { [weak host] words, takeBack in
            guard let host else { return }
            ToastView.showAction(words, actionTitle: String(localized: "Undo"), in: host.view, style: .info) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                takeBack()
            }
        }
    }

    private var world: Discover.World? { store.edition?.world }

    private var navigation: UINavigationController? {
        host?.navigationController ?? host?.presentingViewController?.navigationController
    }

    func open(_ album: Int, from cover: @escaping () -> UIView?) {
        guard let world else { return }
        open(world.album(album), from: cover)
    }

    func open(_ album: Discover.Album, from cover: @escaping () -> UIView?) {
        onOpen?()
        navigation?.push(DiscoverAlbumViewController(album), from: cover)
    }

    func open(_ wall: DiscoverWall) {
        onOpen?()
        navigation?.pushViewController(DiscoverWallViewController(wall, family: family), animated: true)
    }

    func pressCorner(of album: Int) {
        guard let world else { return }
        press(world.album(album), at: store.person.place(world, album))
    }

    func press(_ album: Discover.Album, at place: Discover.Place) {
        perform(DiscoverDeeds.main(at: place), album, from: nil)
    }

    /// Opens the places that sell or give the album, over the button that asked on an iPad.
    func get(_ album: Discover.Album, from source: UIView?) {
        perform(.get, album, from: source)
    }

    /// Marks an album as one the person owns outside of the library, or takes that back.
    func own(_ album: Discover.Album, _ isHeld: Bool) {
        perform(.own(isHeld), album, from: nil)
    }

    /// Plays half a minute of every song of an album, or pauses it.
    func hear(_ album: Discover.Album) {
        perform(.hear(isOn: deeds.isHeard(album)), album, from: nil)
    }

    func menu(for album: Int, from source: UIView) -> UIMenu? {
        world.map { menu(for: $0.album(album), from: source) }
    }

    /// The menu of an album wherever it stands. `isOnItsPage` leaves out what its page shows as buttons.
    func menu(for album: Discover.Album, from source: UIView?, isOnItsPage: Bool = false) -> UIMenu {
        UIMenu(children: deeds.menu(for: album, isOnItsPage: isOnItsPage).map { group in
            UIMenu(options: .displayInline, children: group.map { deed in
                UIAction(title: deed.title, image: UIImage(systemName: deed.symbol)) { [weak self, weak source] _ in
                    self?.perform(deed, album, from: source)
                }
            })
        })
    }

    private func perform(_ deed: DiscoverDeeds.Deed, _ album: Discover.Album, from source: UIView?) {
        feel(deed)
        switch deed {
        case .play: deeds.play(album)
        case .openShelved: deeds.shelved(album).map { navigation?.pushViewController(AlbumDetailViewController(album: $0), animated: true) }
        case .want(let isWanted): deeds.want(album, isWanted)
        case .own(let isHeld): deeds.own(album, isHeld)
        case .get: showOffers(of: album, from: source)
        case .hear: deeds.hear(album)
        case .openArtist: navigation?.pushViewController(Self.artistPage(of: album, in: world), animated: true)
        case .share: share(album, from: source)
        case .dismiss: deeds.dismiss(album)
        }
    }

    private func feel(_ deed: DiscoverDeeds.Deed) {
        switch deed {
        case .want(true), .own(true), .dismiss: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .play: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        default: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    private func showOffers(of album: Discover.Album, from source: UIView?) {
        guard let host else { return }
        FlaccyLifestream.opened(.discoverGetIt)
        DiscoverOffersViewController.present(album, from: host, at: source) { [weak self] in self?.own(album, $0) }
    }

    private func share(_ album: Discover.Album, from source: UIView?) {
        guard let host else { return }
        let sheet = UIActivityViewController(activityItems: DiscoverDeeds.shared(album), applicationActivities: nil)
        sheet.anchorPopover(at: source, fallback: host.view)
        host.present(sheet, animated: true)
    }

    static func artistPage(of album: Discover.Album, in world: Discover.World?) -> UIViewController {
        let artist = DiscoverDeeds.artist(of: album, in: world)
        return ArtistDetailViewController(artist: artist.name, mbid: artist.id)
    }
}
