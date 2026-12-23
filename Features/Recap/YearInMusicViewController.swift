import UIKit
import MidgarCore
import MidgarCommerce

/// Full-screen Year in Music share configurator: swipeable 9:16 story pages
/// with parallax, theme picker, year picker, and one-tap export to Instagram
/// Stories or the system share sheet. Rendered cards are cached per theme so
/// revisiting a theme is instant.
final class YearInMusicViewController: UIViewController {

    private var year: Int
    private var data: YearInMusicData?
    private var artwork = StoryArtwork.empty
    private var themes: [StoryTheme] = []
    private var selectedThemeIndex = 0
    private var slideImages: [UIImage] = []
    private var renderCache: [String: [UIImage]] = [:]
    private var posterCache: [String: UIImage] = [:]
    private var pageViews: [UIImageView] = []

    private let pagesScrollView = UIScrollView()
    private let pagesStack = UIStackView()
    private let pageControl = UIPageControl()
    private let slideTitleLabel = UILabel()
    private let themeRow = UIStackView()
    private let yearButton = UIButton(configuration: .plain())
    private let emptyStack = UIStackView()
    private let actionsRow = UIStackView()
    private var controlsStack = UIStackView()
    private var layoutConstraints: [NSLayoutConstraint] = []
    private var isWideLayout: Bool?
    private weak var shareMenuButton: UIButton?
    private var hasRevealed = false
    private var isOnScreen = false
    private var renderTask: Task<Void, Never>?

    private let selectionFeedback = UISelectionFeedbackGenerator()
    private let impactLight = UIImpactFeedbackGenerator(style: .light)
    private let impactMedium = UIImpactFeedbackGenerator(style: .medium)
    private let notificationFeedback = UINotificationFeedbackGenerator()

    init(year: Int = Calendar.listening.component(.year, from: Date())) {
        self.year = year
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setupTopBar()
        setupPages()
        setupControls()
        reload()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard !hasRevealed, !UIAccessibility.isReduceMotionEnabled else { return }
        pagesStack.alpha = 0
        pagesStack.transform = CGAffineTransform(translationX: 0, y: 36).scaledBy(x: 0.92, y: 0.92)
        controlsStack.alpha = 0
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isOnScreen = true
        revealCards()
    }

    /// Lifts the cards into place and fades the controls in after them the first time the screen shows and the first
    /// card has been drawn, so opening the year feels like a reveal rather than a page load.
    private func revealCards() {
        let firstCardReady = data?.hasContent != true || pageViews.first?.image != nil
        guard !hasRevealed, isOnScreen, firstCardReady else { return }
        hasRevealed = true
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        impactLight.impactOccurred()
        UIView.animate(withDuration: 0.7, delay: 0.05, usingSpringWithDamping: 0.78, initialSpringVelocity: 0.4) {
            self.pagesStack.alpha = 1
            self.pagesStack.transform = .identity
        }
        UIView.animate(withDuration: 0.4, delay: 0.3, options: .curveEaseOut) {
            self.controlsStack.alpha = 1
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateLayoutMode()
        applyPageTransforms()
    }

    /// The story card is 9:16. Tall, it sits above its controls, no wider
    /// than reads well, and takes its height from its width. Wide, there is no height to spare, so the card
    /// takes its width from the height and the controls move beside it.
    private func updateLayoutMode() {
        let wide = view.bounds.width > view.bounds.height * 1.05
        guard wide != isWideLayout else { return }
        isWideLayout = wide
        pagesScrollView.clipsToBounds = wide
        NSLayoutConstraint.deactivate(layoutConstraints)
        let safe = view.safeAreaLayoutGuide
        if wide {
            layoutConstraints = [
                pagesScrollView.topAnchor.constraint(equalTo: safe.topAnchor, constant: 52),
                pagesScrollView.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -16),
                pagesScrollView.widthAnchor.constraint(equalTo: pagesScrollView.heightAnchor, multiplier: 9.0 / 16.0),
                pagesScrollView.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 48),
                controlsStack.leadingAnchor.constraint(equalTo: pagesScrollView.trailingAnchor, constant: 36),
                controlsStack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -24),
                controlsStack.centerYAnchor.constraint(equalTo: pagesScrollView.centerYAnchor),
            ]
        } else {
            let tallest = pagesScrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 4000)
            tallest.priority = UILayoutPriority(250)
            let controlsFill = controlsStack.widthAnchor.constraint(equalTo: safe.widthAnchor, constant: -48)
            controlsFill.priority = UILayoutPriority(999)
            layoutConstraints = [
                pagesScrollView.topAnchor.constraint(equalTo: safe.topAnchor, constant: 56),
                pagesScrollView.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
                pagesScrollView.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -88),
                pagesScrollView.widthAnchor.constraint(equalTo: pagesScrollView.heightAnchor, multiplier: 9.0 / 16.0),
                pagesScrollView.bottomAnchor.constraint(lessThanOrEqualTo: controlsStack.topAnchor, constant: -8),
                tallest,
                controlsStack.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
                controlsStack.widthAnchor.constraint(lessThanOrEqualToConstant: AdaptiveLayout.playerContentMaximumWidth),
                controlsFill,
                controlsStack.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -12),
            ]
        }
        NSLayoutConstraint.activate(layoutConstraints)
        view.setNeedsLayout()
    }

    private func setupTopBar() {
        var closeConfig = UIButton.Configuration.plain()
        closeConfig.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold))
        closeConfig.baseForegroundColor = .white
        let closeButton = UIButton(configuration: closeConfig)
        closeButton.backgroundColor = UIColor.white.withAlphaComponent(0.12)
        closeButton.layer.themedCornerRadius = 17
        closeButton.accessibilityLabel = String(localized: "Close")
        closeButton.accessibilityIdentifier = "yearInMusic.close"
        closeButton.addAction(UIAction { [weak self] _ in
            self?.impactLight.impactOccurred()
            self?.dismiss(animated: true)
        }, for: .touchUpInside)

        var yearConfig = UIButton.Configuration.plain()
        yearConfig.baseForegroundColor = .white
        yearConfig.imagePlacement = .trailing
        yearConfig.imagePadding = 4
        yearConfig.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        yearButton.configuration = yearConfig
        yearButton.showsMenuAsPrimaryAction = true
        yearButton.accessibilityLabel = String(localized: "Change year")

        let topBar = UIStackView(arrangedSubviews: [yearButton, UIView(), closeButton])
        topBar.axis = .horizontal
        topBar.alignment = .center
        topBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topBar)
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            topBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            topBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            closeButton.widthAnchor.constraint(equalToConstant: 34),
            closeButton.heightAnchor.constraint(equalToConstant: 34),
        ])
    }

    private func setupPages() {
        pagesScrollView.isPagingEnabled = true
        pagesScrollView.showsHorizontalScrollIndicator = false
        pagesScrollView.clipsToBounds = false
        pagesScrollView.decelerationRate = .fast
        pagesScrollView.delegate = self
        pagesScrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pagesScrollView)
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(cardsTapped(_:))))

        pagesStack.axis = .horizontal
        pagesStack.alignment = .fill
        pagesStack.distribution = .fillEqually
        pagesStack.translatesAutoresizingMaskIntoConstraints = false
        pagesScrollView.addSubview(pagesStack)

        setupEmptyState()

        NSLayoutConstraint.activate([
            pagesStack.topAnchor.constraint(equalTo: pagesScrollView.contentLayoutGuide.topAnchor),
            pagesStack.bottomAnchor.constraint(equalTo: pagesScrollView.contentLayoutGuide.bottomAnchor),
            pagesStack.leadingAnchor.constraint(equalTo: pagesScrollView.contentLayoutGuide.leadingAnchor),
            pagesStack.trailingAnchor.constraint(equalTo: pagesScrollView.contentLayoutGuide.trailingAnchor),
            pagesStack.heightAnchor.constraint(equalTo: pagesScrollView.frameLayoutGuide.heightAnchor),

            emptyStack.centerXAnchor.constraint(equalTo: pagesScrollView.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: pagesScrollView.centerYAnchor),
            emptyStack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 40),
            emptyStack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -40),
        ])
    }

    private func setupEmptyState() {
        let icon = UIImageView(image: UIImage(systemName: "sparkles", withConfiguration: UIImage.SymbolConfiguration(pointSize: 40, weight: .medium)))
        icon.tintColor = UIColor.white.withAlphaComponent(0.35)
        icon.contentMode = .scaleAspectFit

        let title = UILabel()
        title.text = String(localized: "Nothing here yet")
        title.font = .scaled(.title3, size: 20, weight: .bold)
        title.adjustsFontForContentSizeCategory = true
        title.textColor = .white
        title.textAlignment = .center

        let subtitle = UILabel()
        subtitle.text = String(localized: "Play some music and your Year in Music will build itself. Or pick another year above.")
        subtitle.numberOfLines = 0
        subtitle.textAlignment = .center
        subtitle.textColor = UIColor.white.withAlphaComponent(0.55)
        subtitle.font = .scaled(.body, size: 15, weight: .medium)
        subtitle.adjustsFontForContentSizeCategory = true

        emptyStack.axis = .vertical
        emptyStack.spacing = 10
        emptyStack.alignment = .center
        emptyStack.isHidden = true
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        [icon, title, subtitle].forEach { emptyStack.addArrangedSubview($0) }
        emptyStack.setCustomSpacing(16, after: icon)
        view.addSubview(emptyStack)
    }

    private func setupControls() {
        slideTitleLabel.font = .scaled(.footnote, size: 13, weight: .semibold)
        slideTitleLabel.adjustsFontForContentSizeCategory = true
        slideTitleLabel.textColor = UIColor.white.withAlphaComponent(0.7)
        slideTitleLabel.textAlignment = .center

        pageControl.numberOfPages = StorySlide.allCases.count
        pageControl.currentPageIndicatorTintColor = .white
        pageControl.pageIndicatorTintColor = UIColor.white.withAlphaComponent(0.3)
        pageControl.addAction(UIAction { [weak self] _ in self?.scrollToCurrentPage() }, for: .valueChanged)

        themeRow.axis = .horizontal
        themeRow.spacing = 14
        themeRow.alignment = .center

        actionsRow.axis = .horizontal
        actionsRow.spacing = 12
        actionsRow.distribution = .fillEqually
        actionsRow.addArrangedSubview(makeActionButton(title: String(localized: "Stories"), systemImage: "camera.circle.fill", prominent: true) { [weak self] in
            self?.shareToInstagramStories()
        })
        actionsRow.addArrangedSubview(makeShareMenuButton())

        let controls = UIStackView(arrangedSubviews: [slideTitleLabel, pageControl, themeRow, actionsRow])
        controls.axis = .vertical
        controls.alignment = .center
        controls.spacing = 8
        controls.setCustomSpacing(2, after: slideTitleLabel)
        controls.setCustomSpacing(14, after: themeRow)
        controls.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(controls)
        controlsStack = controls

        NSLayoutConstraint.activate([
            actionsRow.widthAnchor.constraint(equalTo: controls.widthAnchor),
            actionsRow.heightAnchor.constraint(equalToConstant: 50),
        ])
    }

    private func makeActionButton(title: String, systemImage: String, prominent: Bool, action: @escaping () -> Void) -> UIButton {
        var config = prominent ? UIButton.Configuration.filled() : UIButton.Configuration.gray()
        config.title = title
        config.image = UIImage(systemName: systemImage, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        config.imagePadding = 8
        config.cornerStyle = .capsule
        if prominent {
            config.baseBackgroundColor = .white
            config.baseForegroundColor = .black
        } else {
            config.baseBackgroundColor = UIColor.white.withAlphaComponent(0.14)
            config.baseForegroundColor = .white
        }
        let button = WholeWordButton(configuration: config)
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    private func makeShareMenuButton() -> UIButton {
        var config = UIButton.Configuration.gray()
        config.title = String(localized: "Share")
        config.image = UIImage(systemName: "square.and.arrow.up", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        config.imagePadding = 8
        config.cornerStyle = .capsule
        config.baseBackgroundColor = UIColor.white.withAlphaComponent(0.14)
        config.baseForegroundColor = .white
        let button = WholeWordButton(configuration: config)
        button.showsMenuAsPrimaryAction = true
        button.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                completion(self?.shareMenuActions() ?? [])
            }
        ])
        button.accessibilityLabel = String(localized: "Share")
        shareMenuButton = button
        return button
    }

    private func shareMenuActions() -> [UIMenuElement] {
        [
            UIAction(title: String(localized: "This Card"), subtitle: String(localized: "Story size · 9:16"), image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
                self?.shareCurrentSlide()
            },
            UIAction(title: String(localized: "All Four Cards"), subtitle: String(localized: "Instagram carousel · X photo grid"), image: UIImage(systemName: "rectangle.stack")) { [weak self] _ in
                self?.shareAllCards()
            },
            UIAction(title: String(localized: "Poster for Feeds"), subtitle: String(localized: "Everything on one card · 4:5"), image: UIImage(systemName: "rectangle.portrait")) { [weak self] _ in
                self?.sharePoster()
            },
        ]
    }

    private func reload() {
        let data = YearInMusicService.shared.compute(year: year)
        self.data = data
        artwork = StoryArtwork.resolve(for: data)
        renderCache.removeAll()
        posterCache.removeAll()

        themes = StoryTheme.all(for: data, artwork: artwork)
        selectedThemeIndex = min(selectedThemeIndex, themes.count - 1)

        yearButton.configuration?.attributedTitle = AttributedString(
            String(year),
            attributes: AttributeContainer([.font: UIFont.scaled(.headline, size: 17, weight: .bold)])
        )
        yearButton.menu = makeYearMenu()

        let hasContent = data.hasContent
        emptyStack.isHidden = hasContent
        pagesScrollView.isHidden = !hasContent
        [slideTitleLabel, pageControl, themeRow, actionsRow].forEach { $0.alpha = hasContent ? 1 : 0.3 }
        actionsRow.isUserInteractionEnabled = hasContent
        rebuildThemeRow()

        guard hasContent else { return }
        renderSlides(animated: false)
    }

    private func makeYearMenu() -> UIMenu {
        var years = YearInMusicService.shared.availableYears()
        let current = Calendar.listening.component(.year, from: Date())
        if !years.contains(current) { years.insert(current, at: 0) }
        let actions = years.map { candidate in
            UIAction(title: String(candidate), state: candidate == year ? .on : .off) { [weak self] _ in
                guard let self, self.year != candidate else { return }
                self.selectionFeedback.selectionChanged()
                self.year = candidate
                self.reload()
            }
        }
        return UIMenu(children: actions)
    }

    private func rebuildThemeRow() {
        themeRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, theme) in themes.enumerated() {
            let swatch = UIButton(type: .custom)
            swatch.layer.themedCornerRadius = 16
            swatch.accessibilityLabel = String(localized: "\(theme.name) theme")

            let gradient = CAGradientLayer()
            gradient.colors = [theme.gradientColors.first ?? .black, theme.accent].map(\.cgColor)
            gradient.startPoint = CGPoint(x: 0, y: 0)
            gradient.endPoint = CGPoint(x: 1, y: 1)
            gradient.frame = CGRect(x: 0, y: 0, width: 32, height: 32)
            gradient.cornerRadius = 16
            swatch.layer.addSublayer(gradient)

            swatch.layer.borderWidth = index == selectedThemeIndex ? 2.5 : 1
            swatch.layer.borderColor = index == selectedThemeIndex
                ? UIColor.white.cgColor
                : UIColor.white.withAlphaComponent(0.25).cgColor
            swatch.accessibilityTraits = index == selectedThemeIndex ? [.button, .selected] : .button

            swatch.widthAnchor.constraint(equalToConstant: 32).isActive = true
            swatch.heightAnchor.constraint(equalToConstant: 32).isActive = true
            swatch.addAction(UIAction { [weak self] _ in self?.selectTheme(at: index) }, for: .touchUpInside)
            themeRow.addArrangedSubview(swatch)
        }
    }

    private func selectTheme(at index: Int) {
        guard index != selectedThemeIndex else { return }
        selectionFeedback.selectionChanged()
        selectedThemeIndex = index
        rebuildThemeRow()
        renderSlides(animated: true)
    }

    /// Shows the cards for the chosen theme, drawing any it has not drawn yet off the main thread in page order, the
    /// one on screen first, each fading in as it lands, so neither opening the year nor switching theme stalls a frame.
    private func renderSlides(animated: Bool) {
        guard let data, data.hasContent else { return }
        let theme = themes[selectedThemeIndex]
        makePageViews()
        renderTask?.cancel()
        if let cached = renderCache[theme.name] {
            slideImages = cached
            for (index, image) in cached.enumerated() { show(image, onPage: index, animated: animated) }
            updateSlideTitle()
            return
        }
        let artwork = artwork
        let order = StorySlide.allCases.sorted { abs($0.rawValue - currentPage) < abs($1.rawValue - currentPage) }
        renderTask = Task { [weak self] in
            var images = [UIImage?](repeating: nil, count: StorySlide.allCases.count)
            for slide in order {
                let image = await Task.detached(priority: .userInitiated) {
                    StoryCardRenderer.makeImage(slide: slide, data: data, artwork: artwork, theme: theme)
                }.value
                guard let self, !Task.isCancelled else { return }
                images[slide.rawValue] = image
                self.slideImages = images.map { $0 ?? UIImage() }
                if let image { self.show(image, onPage: slide.rawValue, animated: animated || self.hasRevealed) }
                self.revealCards()
            }
            self?.renderCache[theme.name] = images.map { $0 ?? UIImage() }
        }
        updateSlideTitle()
    }

    private func makePageViews() {
        guard pageViews.count != StorySlide.allCases.count else { return }
        pagesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        pageViews = StorySlide.allCases.map { _ in
            let imageView = UIImageView()
            imageView.contentMode = .scaleAspectFit
            imageView.layer.themedCornerRadius = 24
            imageView.layer.cornerCurve = .continuous
            imageView.clipsToBounds = true
            imageView.backgroundColor = UIColor.white.withAlphaComponent(0.06)
            pagesStack.addArrangedSubview(imageView)
            imageView.widthAnchor.constraint(equalTo: pagesScrollView.frameLayoutGuide.widthAnchor).isActive = true
            return imageView
        }
        applyPageTransforms()
    }

    private func show(_ image: UIImage, onPage index: Int, animated: Bool) {
        guard pageViews.indices.contains(index) else { return }
        let imageView = pageViews[index]
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            imageView.image = image
            return
        }
        UIView.transition(with: imageView, duration: 0.28, options: .transitionCrossDissolve) {
            imageView.image = image
        }
    }

    private func applyPageTransforms() {
        let width = pagesScrollView.bounds.width
        guard width > 0, !UIAccessibility.isReduceMotionEnabled else { return }
        for (index, page) in pageViews.enumerated() {
            let offset = (CGFloat(index) * width - pagesScrollView.contentOffset.x) / width
            let distance = min(1, abs(offset))
            let scale = 1 - 0.08 * distance
            page.transform = CGAffineTransform(scaleX: scale, y: scale)
            page.alpha = 1 - 0.35 * distance
        }
    }

    private var currentPage: Int {
        let width = pagesScrollView.bounds.width
        guard width > 0 else { return 0 }
        let page = Int(round(pagesScrollView.contentOffset.x / width))
        return min(max(page, 0), StorySlide.allCases.count - 1)
    }

    /// Steps back or forward a card when the person taps the left or right edge of the cards, where the neighbours
    /// peek in, the way Stories pages do. A tap in the middle leaves the card where it is.
    @objc private func cardsTapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: view)
        let cards = pagesScrollView.frame
        guard point.y >= cards.minY, point.y <= cards.maxY, cards.width > 0 else { return }
        let step = point.x < cards.minX + cards.width * 0.25 ? -1 : (point.x > cards.maxX - cards.width * 0.25 ? 1 : 0)
        let target = currentPage + step
        guard step != 0, StorySlide.allCases.indices.contains(target) else { return }
        pageControl.currentPage = target
        scrollToCurrentPage()
    }

    private func scrollToCurrentPage() {
        selectionFeedback.selectionChanged()
        let offset = CGFloat(pageControl.currentPage) * pagesScrollView.bounds.width
        pagesScrollView.setContentOffset(CGPoint(x: offset, y: 0), animated: true)
    }

    private func updateSlideTitle() {
        let slide = StorySlide.allCases[currentPage]
        let theme = themes.indices.contains(selectedThemeIndex) ? themes[selectedThemeIndex].name : ""
        slideTitleLabel.text = theme.isEmpty ? slide.displayName : "\(slide.displayName) · \(theme)"
        pageControl.currentPage = currentPage
    }

    private var currentSlideImage: UIImage? {
        guard slideImages.indices.contains(currentPage), slideImages[currentPage].size != .zero else { return nil }
        return slideImages[currentPage]
    }

    private func shareToInstagramStories() {
        guard let image = currentSlideImage else { return }
        impactMedium.impactOccurred()

        let sourceApplication = Bundle.main.bundleIdentifier ?? "com.midgarcorp.flaccy"
        guard let url = URL(string: "instagram-stories://share?source_application=\(sourceApplication)"),
              UIApplication.shared.canOpenURL(url),
              let pngData = image.pngData() else {
            shareCurrentSlide()
            return
        }

        let items: [[String: Any]] = [["com.instagram.sharedSticker.backgroundImage": pngData]]
        let options: [UIPasteboard.OptionsKey: Any] = [.expirationDate: Date().addingTimeInterval(300)]
        UIPasteboard.general.setItems(items, options: options)
        UIApplication.shared.open(url)
        MidgarLog.info("Shared Year in Music slide to Instagram Stories", category: .ui)
    }

    private func shareCurrentSlide() {
        guard let image = currentSlideImage else { return }
        shareImages([image])
    }

    /// The four detail cards, excluding the poster: exactly X's four-image
    /// limit, and a ready-made Instagram carousel.
    private func shareAllCards() {
        let coreSlides = StorySlide.allCases.filter { $0 != .poster }
        let images = coreSlides.compactMap { slide in
            slideImages.indices.contains(slide.rawValue) ? slideImages[slide.rawValue] : nil
        }.filter { $0.size != .zero }
        guard !images.isEmpty else { return }
        shareImages(images)
    }

    private func sharePoster() {
        guard let data, data.hasContent else { return }
        let theme = themes[selectedThemeIndex]
        let cacheKey = "\(theme.name)|post"
        let image: UIImage
        if let cached = posterCache[cacheKey] {
            image = cached
        } else {
            guard let rendered = StoryCardRenderer.makeImage(slide: .poster, data: data, artwork: artwork, theme: theme, format: .post) else { return }
            image = rendered
            posterCache[cacheKey] = image
        }
        shareImages([image])
    }

    private func shareImages(_ images: [UIImage]) {
        impactLight.impactOccurred()
        let activity = UIActivityViewController(activityItems: images, applicationActivities: nil)
        activity.completionWithItemsHandler = { [weak self] _, completed, _, _ in
            guard completed, let self else { return }
            notificationFeedback.notificationOccurred(.success)
            ReviewPrompt.note(.peak(.advocacy), from: self)
        }
        activity.anchorPopover(at: shareMenuButton, fallback: view)
        present(activity, animated: true)
    }
}

extension YearInMusicViewController: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        applyPageTransforms()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        selectionFeedback.selectionChanged()
        updateSlideTitle()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        updateSlideTitle()
    }
}
