import FlaccyCore
import UIKit

/// An album's page, whether or not the library has it: one page from top to bottom, on a big window a head that stays over
/// columns that each scroll on their own, and on an open iPhone Duo a page on each side of the fold.
final class DiscoverAlbumViewController: UIViewController, CoverZoomPage {

    /// The narrowest page whose lists stand in two columns.
    private static let leastForLanes = 660.0
    /// From how wide on its header lies on a page that is taller than wide.
    private static let leastLying: CGFloat = 600

    let model: DiscoverAlbumModel
    private lazy var actions = DiscoverActions(host: self)
    private lazy var foot = makeFoot()
    private let backdrop = AmbientPaletteBackdropView()
    private let header = DiscoverAlbumHeader()
    private let status = DiscoverStatusView()
    private let sources = UITextView()
    private let tracks = DiscoverTracksPart()
    private let critics = DiscoverCriticsPart()
    private lazy var parts = makeParts()
    private var columns: [UIScrollView] = []
    private var sheet: Discover.Sheet?
    private var fold: ClosedRange<CGFloat>?
    private var accent = UIColor.white

    var zoomLanding: UIView { header.cover }

    init(_ album: Discover.Album) {
        model = DiscoverAlbumModel(album)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .black
        navigationItem.largeTitleDisplayMode = .never
        setupBackdrop()
        setupHeader()
        setupSources()
        setupMenu()
        status.onRetry = { [weak self] in self?.model.read() }
        tracks.onOwned = { [weak self] in self?.playOwned($0) }
        model.onChange = { [weak self] in self?.render() }
        NotificationCenter.default.addObserver(self, selector: #selector(previewChanged), name: PreviewPlayer.didChange, object: nil)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (page: DiscoverAlbumViewController, _) in page.render() }
        model.read()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        setBarsDark(true)
        FlaccyLifestream.opened(.discoverAlbum)
        foot.stand(on: self)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setBarsDark(false)
        if model.isPlaying, isMovingFromParent { PreviewPlayer.shared.stop() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        backdrop.frame = view.bounds
        arrange()
    }

    @objc private func previewChanged() {
        header.show(model, accent: accent)
        tracks.followPreview()
    }

    private func setupBackdrop() {
        backdrop.frame = view.bounds
        view.addSubview(backdrop)
        backdrop.apply(Self.beginning(of: model.album), animated: false)
        header.cover.onPicture = { [weak self] picture in self?.takeColours(of: picture) }
    }

    /// What the page wears until the cover has come: shades of the colour the cover is mostly in, where that is known.
    private static func beginning(of album: Discover.Album) -> ArtworkPalette {
        guard album.colour != 0 else { return ArtworkPaletteExtractor.fallbackPalette(seed: album.title) }
        let (red, green, blue) = (album.colour >> 16 & 0xFF, album.colour >> 8 & 0xFF, album.colour & 0xFF)
        return ArtworkPalette(colors: [1, 0.66, 0.85, 0.5].map { shade in
            UIColor(red: CGFloat(red) / 255 * shade, green: CGFloat(green) / 255 * shade, blue: CGFloat(blue) / 255 * shade, alpha: 1)
        })
    }

    private func takeColours(of picture: UIImage) {
        ArtworkPaletteExtractor.palette(for: picture, cacheKey: "discover\0\(model.album.id)", fallbackSeed: model.album.title) { [weak self] palette in
            guard let self else { return }
            backdrop.apply(palette, animated: view.window != nil)
            accent = AlbumDetailViewController.readableAccent(from: palette)
            header.show(model, accent: accent)
        }
    }

    private func setupHeader() {
        header.onArtist = { [weak self] in
            guard let self else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            navigationController?.pushViewController(DiscoverActions.artistPage(of: model.album, in: model.world), animated: true)
        }
        header.onMain = { [weak self] in self.map { $0.actions.press($0.model.album, at: $0.model.standing) } }
        header.onGet = { [weak self] button in self.map { $0.actions.get($0.model.album, from: button) } }
        header.onPreview = { [weak self] in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.model.togglePreviews()
        }
    }

    private func setupSources() {
        sources.isEditable = false
        sources.isScrollEnabled = false
        sources.backgroundColor = .clear
        sources.textContainerInset = .zero
        sources.textContainer.lineFragmentPadding = 0
        sources.adjustsFontForContentSizeCategory = true
        sources.linkTextAttributes = [.foregroundColor: UIColor.white.withAlphaComponent(0.8), .underlineStyle: NSUnderlineStyle.single.rawValue]
    }

    private func setupMenu() {
        let item = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] give in give(self?.menu() ?? []) },
        ]))
        item.accessibilityLabel = String(localized: "More")
        navigationItem.rightBarButtonItem = item
    }

    private func makeFoot() -> DiscoverAlbumFoot {
        DiscoverAlbumFoot(
            on: self, get: { [weak self] in self.map { $0.actions.get($0.model.album, from: nil) } },
            main: { [weak self] in self.map { $0.actions.press($0.model.album, at: $0.model.standing) } }
        )
    }

    private func menu() -> [UIMenuElement] {
        var children = actions.menu(for: model.album, from: header.cover, isOnItsPage: true).children
        if let url = model.story?.url {
            children.append(UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "Read on Wikipedia"), image: UIImage(systemName: "book")) { _ in UIApplication.shared.open(url) },
            ]))
        }
        return children
    }

    private func makeParts() -> [Discover.Section: DiscoverPart] {
        let people = DiscoverListPart(.people) { DiscoverAlbumLines.people($0) }
        people.onArtist = { [weak self] name in
            self?.navigationController?.pushViewController(ArtistDetailViewController(artist: name), animated: true)
        }
        let more = DiscoverShelfPart(.more) { model in (model.others, model.album.artists.first.flatMap { model.place == nil ? nil : .artist($0) }) }
        let near = DiscoverShelfPart(.near) { ($0.near, nil) }
        more.delegate = actions
        near.delegate = actions
        return [
            .you: DiscoverYouPart(), .critics: critics, .tracks: tracks, .story: DiscoverStoryPart(), .people: people,
            .world: DiscoverListPart(.world) { DiscoverAlbumLines.world($0) }, .honours: DiscoverListPart(.honours) { DiscoverAlbumLines.honours($0) },
            .details: DiscoverListPart(.details) { DiscoverAlbumLines.details($0) }, .more: more, .near: near,
        ]
    }

    /// Lays the page out for the room it has: once, and again when a turn or a window gives it other columns.
    private func arrange() {
        let room = view.bounds.inset(by: view.safeAreaInsets)
        guard room.width > 0 else { return }
        let fresh = Discover.Sheet(width: room.width, height: view.bounds.height - DiscoverMetrics.bars)
        let fold = fresh.columns.count == 1 ? view.foldFromLeadingEdge : nil
        guard fresh != sheet || fold != self.fold else { return }
        (sheet, self.fold) = (fresh, fold)
        columns.forEach { $0.removeFromSuperview() }
        columns = []
        if let fold {
            layPages(beside: fold, margin: fresh.margin)
        } else {
            header.arrange(lies: fresh.columns.count > 1 || room.width >= Self.leastLying || room.width > room.height, width: room.width - 2 * fresh.margin)
            if fresh.columns.count == 1 { layOnePage(fresh) } else { layColumns(fresh) }
        }
        render()
    }

    /// A column of parts. On one page a wide one has its lists in two columns, and its shelves reach the page's edges.
    private func stack(_ sections: [Discover.Section], width: CGFloat, isRoomy: Bool, margin: CGFloat = 0) -> UIStackView {
        let parts = sections.compactMap { self.parts[$0] }
        let stack = UIStackView(arrangedSubviews: parts)
        stack.axis = .vertical
        stack.spacing = 34
        for part in parts {
            part.isRoomy = isRoomy
            part.lanes = !isRoomy && width >= Self.leastForLanes ? 2 : 1
            part.bleed = margin
        }
        return stack
    }

    private func scroll(_ stack: UIStackView) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        scroll.indicatorStyle = .white
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        view.addSubview(scroll)
        columns.append(scroll)
        return scroll
    }

    private func layOnePage(_ sheet: Discover.Sheet) {
        let stack = stack(sheet.columns[0].sections, width: sheet.columns[0].width, isRoomy: false, margin: sheet.margin)
        stack.insertArrangedSubview(header, at: 0)
        stack.insertArrangedSubview(status, at: 1)
        stack.addArrangedSubview(sources)
        stack.setCustomSpacing(26, after: header)
        let scroll = scroll(stack)
        scroll.delegate = self
        setContentScrollView(scroll)
        nameThePage(visibility: 0)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -32),
            stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: sheet.margin),
            stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -sheet.margin),
        ])
    }

    /// An open book: the album and what was said of it on the page before the fold, its songs, its story and its people on
    /// the one after it, each scrolling on its own.
    private func layPages(beside fold: ClosedRange<CGFloat>, margin: CGFloat) {
        let guide = view.safeAreaLayoutGuide
        let start = view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? view.safeAreaInsets.right : view.safeAreaInsets.left
        let width = fold.lowerBound - start - margin
        header.arrange(lies: false, width: width)
        let spread = Discover.Sheet(width: Discover.Board.stageWidth, height: Discover.Board.stageHeight).columns
        let (said, told) = (stack(spread[1].sections, width: width, isRoomy: false), stack(spread[0].sections, width: width, isRoomy: false))
        said.insertArrangedSubview(header, at: 0)
        said.insertArrangedSubview(status, at: 1)
        said.setCustomSpacing(26, after: header)
        told.addArrangedSubview(sources)
        let (first, second) = (scroll(said), scroll(told))
        first.delegate = self
        setContentScrollView(first)
        nameThePage(visibility: 0)
        NSLayoutConstraint.activate([first, second].flatMap { page in
            [page.topAnchor.constraint(equalTo: view.topAnchor), page.bottomAnchor.constraint(equalTo: view.bottomAnchor)]
        } + zip([said, told], [first, second]).flatMap { stack, page in
            [
                stack.topAnchor.constraint(equalTo: page.contentLayoutGuide.topAnchor, constant: 12),
                stack.bottomAnchor.constraint(equalTo: page.contentLayoutGuide.bottomAnchor, constant: -32),
            ]
        } + [
            first.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            first.trailingAnchor.constraint(equalTo: view.leadingAnchor, constant: fold.lowerBound),
            second.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: fold.upperBound),
            second.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            said.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: margin), said.trailingAnchor.constraint(equalTo: first.frameLayoutGuide.trailingAnchor),
            told.leadingAnchor.constraint(equalTo: second.frameLayoutGuide.leadingAnchor), told.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -margin),
        ])
    }

    /// Names the page in its bar as far as the large name has gone under it. An iPad's tabs across the top leave no room for
    /// a name, which would be given a row of its own below them, empty while the large one is in sight.
    private func nameThePage(visibility: CGFloat) {
        guard (tabBarController as? AppTabBarController)?.padSidebar?.tabsLieAcrossTheTop != true else {
            if navigationItem.titleView != nil { navigationItem.titleView = nil }
            return
        }
        navigationItem.setFittingTitle(model.album.title, visibility: visibility)
    }

    private func layColumns(_ sheet: Discover.Sheet) {
        header.removeFromSuperview()
        view.addSubview(header)
        header.translatesAutoresizingMaskIntoConstraints = false
        setContentScrollView(nil)
        navigationItem.titleView = nil
        navigationItem.title = nil
        navigationItem.backButtonTitle = model.album.title
        let guide = view.safeAreaLayoutGuide
        var constraints = [
            header.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: sheet.margin),
            header.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -sheet.margin),
        ]
        var edge = guide.leadingAnchor
        for (place, column) in sheet.columns.enumerated() {
            let stack = stack(column.sections, width: column.width, isRoomy: true)
            if place == 0 { stack.insertArrangedSubview(status, at: 0) }
            if place == sheet.columns.count - 1 { stack.addArrangedSubview(sources) }
            let scroll = scroll(stack)
            scroll.contentInset.bottom = view.safeAreaInsets.bottom + 24
            constraints += [
                scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 20), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                scroll.leadingAnchor.constraint(equalTo: edge, constant: place == 0 ? sheet.margin : sheet.gap),
                scroll.widthAnchor.constraint(equalToConstant: column.width),
                stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 4),
                stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
                stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor), stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor),
            ]
            edge = scroll.trailingAnchor
        }
        NSLayoutConstraint.activate(constraints)
    }

    private func render() {
        guard isViewLoaded, sheet != nil else { return }
        header.show(model, accent: accent)
        foot.show(model.standing, canGet: model.isToBeBettered)
        parts.values.forEach { $0.show(model) }
        status.show(model)
        sources.attributedText = DiscoverSources.album(article: model.story?.url)
            .attributed(font: .scaled(.footnote, size: 12, weight: .regular, maxSize: 20), colour: .white.withAlphaComponent(0.5))
    }

    /// Plays the library's copy of the album from a song it has.
    private func playOwned(_ place: Int) {
        guard let album = model.shelved else { return }
        let key = ListenHistory.titleKey(model.lines[place].song.title)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        AudioPlayer.shared.play(album.tracks, startingAt: album.tracks.firstIndex { ListenHistory.titleKey($0.title) == key } ?? 0)
    }
}

extension DiscoverAlbumViewController: UIScrollViewDelegate {

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard sheet?.columns.count == 1, scrollView === columns.first else { return }
        nameThePage(visibility: titleVisibility(behind: header.heading, in: scrollView))
    }
}

/// Says that the reviews, the songs and the credits are on their way, or why they are not coming.
final class DiscoverStatusView: UIStackView {

    private let spinner = UIActivityIndicatorView(style: .medium)
    private let label = DiscoverPart.label("", size: 15, strength: 0.7, style: .subheadline)
    private let button = DiscoverPart.button(String(localized: "Try Again"))
    var onRetry: (() -> Void)?

    init() {
        super.init(frame: .zero)
        spacing = 10
        alignment = .center
        spinner.color = .white
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.onRetry?()
        }, for: .touchUpInside)
        for view in [spinner, label, button] { addArrangedSubview(view) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(_ model: DiscoverAlbumModel) {
        let isWaiting = model.isReading && model.details == nil
        isHidden = !isWaiting && model.failure == nil
        if isWaiting { spinner.startAnimating() } else { spinner.stopAnimating() }
        button.isHidden = isWaiting
        label.text = isWaiting ? String(localized: "Reading its reviews, songs and credits") : model.failure.map(Self.words)
    }

    private static func words(_ failure: DiscoverClient.Failure) -> String {
        switch failure {
        case .unreachable: String(localized: "Its reviews and credits need a connection.")
        case .server(let status): String(localized: "Its reviews and credits didn't come: the server gave an error (\(status)).")
        }
    }
}
