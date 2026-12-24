import FlaccyCore
import UIKit

extension ArtistDetailViewController: UICollectionViewDelegate {

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .song(let url):
            let queue = currentSongs.map(\.track)
            guard let start = queue.firstIndex(where: { $0.fileURL == url }) else { return }
            impactLight.impactOccurred()
            AudioPlayer.shared.play(queue, startingAt: start)
        case .feature(let which):
            guard let album = which == .latest ? library.latest : library.favourite else { return }
            open(album, from: item)
        case .release(let id):
            guard let album = albums.first(where: { $0.id == id }) else { return }
            open(album, from: item)
        case .appearance(let id):
            guard let album = appearsOn.first(where: { $0.id == id }) else { return }
            open(album, from: item)
        case .member(let index, let mbid):
            guard let member = rail(at: index)?.members.first(where: { $0.mbid == mbid }) else { return }
            openArtist(member.name, mbid: member.mbid)
        case .similar(let name):
            openArtist(name, mbid: nil)
        case .link(let kind):
            guard let link = profile?.links.first(where: { $0.kind == kind }), let url = URL(string: link.url) else { return }
            open(url)
        case .hero, .actions, .listening, .lacking, .story, .fact, .footer:
            break
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .hero?, .actions?, .listening?, .lacking?, .story?, .fact?, .footer?, nil: false
        default: true
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let item = dataSource.itemIdentifier(for: indexPath) else { return nil }
        switch item {
        case .song(let url):
            guard let track = currentSongs.first(where: { $0.track.fileURL == url })?.track else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                guard let self else { return nil }
                return TrackContextMenu.build(
                    for: track,
                    in: self,
                    push: { [weak self] controller in self?.navigationController?.pushViewController(controller, animated: true) },
                    context: TrackContextMenu.Context(hideGoToArtist: true)
                )
            }
        case .release(let id), .appearance(let id):
            guard let album = (albums + appearsOn).first(where: { $0.id == id }) else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                guard let self else { return nil }
                return AlbumContextMenu.build(for: album, in: self)
            }
        case .feature(let which):
            guard let album = which == .latest ? library.latest : library.favourite else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                guard let self else { return nil }
                return AlbumContextMenu.build(for: album, in: self)
            }
        case .link(let kind):
            guard let link = profile?.links.first(where: { $0.kind == kind }), let url = URL(string: link.url) else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                UIMenu(children: [
                    UIAction(title: String(localized: "Copy Link"), image: UIImage(systemName: "doc.on.doc")) { _ in
                        UIPasteboard.general.url = url
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    },
                ])
            }
        default:
            return nil
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let offset = scrollView.contentOffset.y
        if let hero = collectionView.cellForItem(at: IndexPath(item: 0, section: 0)) as? ArtistHeroCell {
            hero.follow(offset: offset)
        }
        let heroHeight = ArtistHeroCell.height(for: view.bounds.size)
        let barBottom = view.safeAreaInsets.top
        let fadeStart = heroHeight - barBottom - 90
        navigationItem.setFittingTitle(artistName, visibility: min(1, max(0, (offset - fadeStart) / 50)))
        setBarSolid(offset > fadeStart + 40)
    }

    /// Before iOS 26 the bar has no glass of its own, so once the hero has scrolled away it takes a dark blur
    /// to keep Back and the title readable over the page, and goes clear again over the photo.
    func setBarSolid(_ solid: Bool) {
        guard #unavailable(iOS 26.0), solid != barSolid else { return }
        barSolid = solid
        let appearance = UINavigationBarAppearance()
        if solid {
            appearance.configureWithDefaultBackground()
            appearance.backgroundEffect = UIBlurEffect(style: .systemChromeMaterialDark)
        } else {
            appearance.configureWithTransparentBackground()
        }
        navigationItem.standardAppearance = appearance
        navigationItem.scrollEdgeAppearance = appearance
        navigationItem.compactAppearance = appearance
    }

    /// Opens an album out of the cover `item` shows.
    private func open(_ album: Album, from item: ArtistPageItem) {
        impactLight.impactOccurred()
        navigationController?.push(AlbumDetailViewController(album: album)) { [weak self] in
            self?.collectionView.zoomCover(at: self?.dataSource.indexPath(for: item))
        }
    }

    func push(_ controller: UIViewController) {
        impactLight.impactOccurred()
        navigationController?.pushViewController(controller, animated: true)
    }

    /// Opens another artist's page: a member, a band a person plays in, or one fans also like. The library's
    /// records of theirs come with it, and MusicBrainz's id when it is known.
    func openArtist(_ name: String, mbid: String?) {
        push(ArtistDetailViewController(artist: name, mbid: mbid))
    }

    func open(_ url: URL) {
        impactLight.impactOccurred()
        UIApplication.shared.open(url)
    }

    func choose(_ pick: ArtistSongsState.Pick) {
        guard pick != songs.pick else { return }
        songs.choose(pick)
        applySnapshot(animated: true)
    }

    func choose(shelf: ReleaseShelf) {
        guard shelf != self.shelf else { return }
        self.shelf = shelf
        applySnapshot(animated: true)
    }

    func toggleSongs() {
        songs.expanded.toggle()
        applySnapshot(animated: true)
    }

    func toggleStory() {
        storyExpanded.toggle()
        reconfigure(where: { $0 == .story })
    }

    /// Plays the owned songs the history has no play of, shuffled, so the catalogue's corners get their turn.
    func playUnheard() {
        guard let listening else { return }
        let unheard = library.unheard(listening).shuffled()
        guard !unheard.isEmpty else { return }
        impactMedium.impactOccurred()
        AudioPlayer.shared.play(unheard, startingAt: 0)
        ToastView.show(String(localized: "Playing \(unheard.count) unheard songs"), in: view, style: .success)
    }

    /// The More button's menu: songs not heard yet, the artist's MusicBrainz entry and their own links.
    func moreMenu() -> UIMenu {
        var play: [UIMenuElement] = []
        if let listening {
            let count = library.unheard(listening).count
            if count > 0 {
                play.append(UIAction(title: String(localized: "Play \(count) Unheard Songs"), image: UIImage(systemName: "sparkles")) { [weak self] _ in
                    self?.playUnheard()
                })
            }
        }
        if let download = RemoteDownloadActions.standingEntry(for: library.owned, in: self) { play.append(download) }
        var places: [UIMenuElement] = []
        if let mbid = profile?.mbid, let url = ArtistPageCopy.musicBrainzURL(mbid) {
            places.append(UIAction(title: String(localized: "Open in MusicBrainz"), image: UIImage(systemName: "info.circle")) { [weak self] _ in
                self?.open(url)
            })
        }
        for source in storyLinks {
            let image = source.mark.flatMap { UIImage.brandMark($0, side: 17) } ?? UIImage(systemName: "book")
            places.append(UIAction(title: String(localized: "Open in \(source.label)"), image: image) { [weak self] _ in
                self?.open(source.url)
            })
        }
        for link in profile?.links ?? [] {
            guard let url = URL(string: link.url) else { continue }
            places.append(UIAction(title: ArtistPageCopy.link(link.kind), image: UIImage(systemName: ArtistPageCopy.linkSymbol(link.kind))) { [weak self] _ in
                self?.open(url)
            })
        }
        return UIMenu(children: [
            UIMenu(options: .displayInline, children: play),
            UIMenu(options: .displayInline, children: places),
        ].filter { !$0.children.isEmpty })
    }

    /// The artist's photo on its own, to look at closely; pinch to zoom, tap or swipe down to close.
    func showPhoto() {
        guard let photo else { return }
        impactLight.impactOccurred()
        present(ArtistPhotoViewController(image: photo, name: artistName), animated: true)
    }
}

/// A photo full screen on black, zoomable, closed by a tap, a swipe down or the close button.
final class ArtistPhotoViewController: UIViewController, UIScrollViewDelegate {

    private let image: UIImage
    private let name: String
    private let scrollView = UIScrollView()
    private let imageView = UIImageView()

    init(image: UIImage, name: String) {
        self.image = image
        self.name = name
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        overrideUserInterfaceStyle = .dark
        scrollView.delegate = self
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 4
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(scrollView)
        imageView.image = image
        imageView.contentMode = .scaleAspectFit
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = String(localized: "Photo of \(name)")
        scrollView.addSubview(imageView)

        var close = UIButton.Configuration.plain()
        close.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        close.baseForegroundColor = .white
        let closeButton = UIButton(configuration: close, primaryAction: UIAction { [weak self] _ in self?.dismissPhoto() })
        closeButton.accessibilityLabel = String(localized: "Close")
        let capsule = LiquidGlass.capsule(hosting: closeButton, height: 44)
        capsule.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(capsule)
        NSLayoutConstraint.activate([
            capsule.widthAnchor.constraint(equalToConstant: 44),
            capsule.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            capsule.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
        ])

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(zoom(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissPhoto))
        tap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(tap)
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(dismissPhoto))
        swipe.direction = .down
        scrollView.addGestureRecognizer(swipe)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard scrollView.zoomScale == 1 else { return }
        imageView.frame = scrollView.bounds
        scrollView.contentSize = scrollView.bounds.size
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    @objc private func zoom(_ gesture: UITapGestureRecognizer) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if scrollView.zoomScale > 1 {
            scrollView.setZoomScale(1, animated: true)
        } else {
            let point = gesture.location(in: imageView)
            scrollView.zoom(to: CGRect(x: point.x - 80, y: point.y - 80, width: 160, height: 160), animated: true)
        }
    }

    @objc private func dismissPhoto() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        dismiss(animated: true)
    }
}
