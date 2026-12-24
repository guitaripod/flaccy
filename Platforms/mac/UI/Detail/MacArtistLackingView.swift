import AppKit
import FlaccyCore

/// The records of an artist that the library does not have, as a shelf of Discover's on the artist's own page on the Mac. It
/// takes no room while there are none.
final class MacArtistLackingView: NSView {

    private let lacking: DiscoverLacking
    private let shelf = MacDiscoverShelfView()
    private let actions: MacDiscoverActions
    private var observer: NSObjectProtocol?

    /// `pages` are those opened on the stack the page of `host` stands on.
    init(artist: String, mbid: @escaping () -> String?, host: NSViewController, pages: MacDiscoverPages?) {
        lacking = DiscoverLacking(artist: artist, mbid: mbid)
        actions = MacDiscoverActions(host: host, pages: pages)
        super.init(frame: .zero)
        isHidden = true
        shelf.delegate = actions
        shelf.translatesAutoresizingMaskIntoConstraints = false
        addSubview(shelf)
        NSLayoutConstraint.activate([
            shelf.topAnchor.constraint(equalTo: topAnchor),
            shelf.leadingAnchor.constraint(equalTo: leadingAnchor),
            shelf.trailingAnchor.constraint(equalTo: trailingAnchor),
            shelf.bottomAnchor.constraint(equalTo: bottomAnchor),
            shelf.heightAnchor.constraint(equalToConstant: MacDiscoverShelfView.height(cover: ArtistDetailViewController.recordWidth, holdsDoors: false)),
        ])
        lacking.onChange = { [weak self] in self?.show() }
        observer = NotificationCenter.default.addObserver(forName: PreviewPlayer.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.shelf.followPreview() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    isolated deinit { observer.map(NotificationCenter.default.removeObserver) }

    /// Looks the artist up, and again once the page knows more of who they are.
    func open() { lacking.open() }

    private func show() {
        guard let found = lacking.shelf, !found.albums.isEmpty else { return isHidden = true }
        isHidden = false
        shelf.show(MacDiscoverShelfView.Content(
            title: DiscoverCopy.notInYourLibrary, subtitle: DiscoverCopy.albums(found.albums.count),
            cards: found.albums.prefix(Discover.Page.onShelf).map { Discover.Card(album: $0) }, doors: [], kind: nil, wall: .artist(found.artist),
            world: found.world, person: found.person, day: found.day,
            fit: MacDiscoverShelfView.Fit(cover: ArtistDetailViewController.recordWidth, sides: (0, 0))
        ))
    }
}
