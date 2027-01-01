import MidgarCommerce
import MidgarCore
import MidgarPortal
import Photos
import UIKit

/// The chart share composer: the card as it will be sent, over a wash of its own colours, with what it shows, the
/// period, the shape and the theme under it, and one tap to send it. The card is a PNG drawn by `ChartCardRenderer`;
/// Share sends it with the chart's flaccy.link page beside it when the person keeps the link on, Stories hands it to
/// Instagram, and Save puts the PNG in Photos. A swipe across the card moves to the next kind of card.
final class ChartShareViewController: UIViewController {

    private let session: ChartShareSession
    private var period: ChartPeriod
    private var kind: ChartShareKind
    private var format: StoryFormat = .story
    private var themeIndex = 0
    private var themes: [StoryTheme] = []
    private var data: RecapData?
    private var showGeneration = 0

    private let backdrop = UIImageView()
    private let cardView = UIImageView()
    private let cardShadow = UIView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let emptyLabel = UILabel()
    private let kindRow = UIStackView()
    private var kindButtons: [ChartShareKind: UIButton] = [:]
    private let periodControl = FittingSegmentedControl()
    private let formatControl = FittingSegmentedControl()
    private let themeRow = UIStackView()
    private let linkSwitch = UISwitch()
    private lazy var kindScroll = SidewaysRow(kindRow)
    private let linkLabel = UILabel()
    private let passSwitch = UISwitch()
    private var passRow: UIView?
    private var shareButton: UIButton!
    private var storiesButton: UIButton!
    private var saveButton: UIButton!
    private var cardAspect: NSLayoutConstraint?
    private var layoutConstraints: [NSLayoutConstraint] = []
    private var isWideLayout: Bool?
    private let controls = UIStackView()

    private let selection = UISelectionFeedbackGenerator()
    private let impactLight = UIImpactFeedbackGenerator(style: .light)
    private let impactMedium = UIImpactFeedbackGenerator(style: .medium)
    private let notification = UINotificationFeedbackGenerator()

    private static let includeLinkKey = "chartShare.includeLink"

    init(viewModel: ChartsViewModel, period: ChartPeriod, kind: ChartShareKind = .artists) {
        session = ChartShareSession(viewModel: viewModel)
        self.period = period
        self.kind = kind
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.accessibilityIdentifier = "chartShare"
        setupBackdrop()
        setupTopBar()
        setupCard()
        setupControls()
        updateFormatAspect()
        show(animated: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateLayoutMode()
        cardShadow.layer.shadowPath = UIBezierPath(roundedRect: cardShadow.bounds, cornerRadius: 22).cgPath
    }

    private func setupBackdrop() {
        backdrop.contentMode = .scaleAspectFill
        backdrop.alpha = 0.55
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        blur.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(backdrop)
        view.addSubview(blur)
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor, constant: -60),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: 60),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: -60),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: 60),
            blur.topAnchor.constraint(equalTo: view.topAnchor),
            blur.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            blur.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    private func setupTopBar() {
        let title = UILabel()
        title.text = String(localized: "Share Your Chart")
        title.font = .scaled(.headline, size: 17, weight: .bold, maxSize: 24)
        title.adjustsFontForContentSizeCategory = true
        title.textColor = .white
        title.accessibilityTraits = .header

        var closeConfig = UIButton.Configuration.plain()
        closeConfig.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold))
        closeConfig.baseForegroundColor = .white
        let close = UIButton(configuration: closeConfig)
        close.backgroundColor = UIColor.white.withAlphaComponent(0.12)
        close.layer.themedCornerRadius = 17
        close.accessibilityLabel = String(localized: "Close")
        close.accessibilityIdentifier = "chartShare.close"
        close.addAction(UIAction { [weak self] _ in
            self?.impactLight.impactOccurred()
            self?.dismiss(animated: true)
        }, for: .touchUpInside)

        let bar = UIStackView(arrangedSubviews: [title, UIView(), close])
        bar.alignment = .center
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            bar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            bar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            close.widthAnchor.constraint(equalToConstant: 34),
            close.heightAnchor.constraint(equalToConstant: 34),
        ])
    }

    private func setupCard() {
        cardShadow.translatesAutoresizingMaskIntoConstraints = false
        cardShadow.layer.shadowColor = UIColor.black.cgColor
        cardShadow.layer.shadowOpacity = 0.55
        cardShadow.layer.shadowRadius = 30
        cardShadow.layer.shadowOffset = CGSize(width: 0, height: 16)
        view.addSubview(cardShadow)

        cardView.contentMode = .scaleAspectFit
        cardView.clipsToBounds = true
        cardView.layer.cornerRadius = 22
        cardView.layer.cornerCurve = .continuous
        cardView.backgroundColor = UIColor.white.withAlphaComponent(0.06)
        cardView.isUserInteractionEnabled = true
        cardView.isAccessibilityElement = true
        cardView.accessibilityTraits = .image
        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.leaveSizeToPage()
        cardShadow.addSubview(cardView)

        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(cardSwiped(_:)))
            swipe.direction = direction
            cardView.addGestureRecognizer(swipe)
        }

        spinner.color = .white
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        cardShadow.addSubview(spinner)

        emptyLabel.font = .scaled(.body, size: 15, weight: .medium)
        emptyLabel.adjustsFontForContentSizeCategory = true
        emptyLabel.textColor = UIColor.white.withAlphaComponent(0.7)
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.isHidden = true
        emptyLabel.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        cardShadow.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: cardShadow.topAnchor),
            cardView.bottomAnchor.constraint(equalTo: cardShadow.bottomAnchor),
            cardView.leadingAnchor.constraint(equalTo: cardShadow.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: cardShadow.trailingAnchor),
            spinner.centerXAnchor.constraint(equalTo: cardShadow.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: cardShadow.centerYAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: cardShadow.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: cardShadow.leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(equalTo: cardShadow.trailingAnchor, constant: -24),
        ])
    }

    private func setupControls() {
        kindRow.axis = .horizontal
        kindRow.spacing = 8
        for option in ChartShareKind.allCases {
            let button = makeChip(for: option)
            kindButtons[option] = button
            kindRow.addArrangedSubview(button)
        }
        kindScroll.alwaysBounceHorizontal = true
        kindScroll.clipsToBounds = false
        kindScroll.heightAnchor.constraint(equalToConstant: 38).isActive = true

        for (index, option) in ChartPeriod.allCases.enumerated() {
            periodControl.insertSegment(withTitle: option.shortName, at: index, animated: false)
        }
        periodControl.selectedSegmentIndex = ChartPeriod.allCases.firstIndex(of: period) ?? 0
        styleSegmented(periodControl)
        periodControl.accessibilityIdentifier = "chartShare.period"
        periodControl.accessibilityLabel = String(localized: "Period")
        periodControl.accessibilityValue = period.shareTitle
        periodControl.addAction(UIAction { [weak self] _ in self?.periodChanged() }, for: .valueChanged)

        formatControl.insertSegment(withTitle: String(localized: "Story"), at: 0, animated: false)
        formatControl.insertSegment(withTitle: String(localized: "Post"), at: 1, animated: false)
        formatControl.selectedSegmentIndex = 0
        styleSegmented(formatControl)
        formatControl.addAction(UIAction { [weak self] _ in self?.formatChanged() }, for: .valueChanged)

        themeRow.axis = .horizontal
        themeRow.spacing = 12
        themeRow.alignment = .center

        let shapeRow = UIStackView(arrangedSubviews: [formatControl, UIView(), themeRow])
        shapeRow.alignment = .center
        shapeRow.spacing = 12

        linkLabel.text = String(localized: "Add a link to the chart's page")
        linkLabel.font = .scaled(.subheadline, size: 14, weight: .medium, maxSize: 20)
        linkLabel.adjustsFontForContentSizeCategory = true
        linkLabel.textColor = UIColor.white.withAlphaComponent(0.75)
        linkLabel.numberOfLines = 0
        linkSwitch.isOn = UserDefaults.standard.object(forKey: Self.includeLinkKey) as? Bool ?? true
        linkSwitch.onTintColor = UIColor.white.withAlphaComponent(0.55)
        linkSwitch.accessibilityLabel = linkLabel.text
        linkSwitch.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            selection.selectionChanged()
            UserDefaults.standard.set(linkSwitch.isOn, forKey: Self.includeLinkKey)
        }, for: .valueChanged)
        linkSwitch.setContentCompressionResistancePriority(.required, for: .vertical)
        let linkRow = UIStackView(arrangedSubviews: [linkLabel, linkSwitch])
        linkRow.alignment = .center
        linkRow.spacing = 12

        storiesButton = makeActionButton(title: String(localized: "Stories"), systemImage: "camera.circle.fill", prominent: false) { [weak self] in
            self?.shareToStories()
        }
        saveButton = makeActionButton(title: String(localized: "Save"), systemImage: "square.and.arrow.down", prominent: false) { [weak self] in
            self?.saveToPhotos()
        }
        shareButton = makeActionButton(title: String(localized: "Share"), systemImage: "square.and.arrow.up", prominent: true) { [weak self] in
            self?.shareCard()
        }
        shareButton.accessibilityIdentifier = "chartShare.share"
        let actions = UIStackView(arrangedSubviews: [storiesButton, saveButton, shareButton])
        actions.spacing = 10
        actions.distribution = .fillEqually

        passRow = makePassRow()
        let rows = [kindScroll, periodControl, shapeRow, linkRow] + (passRow.map { [$0] } ?? [])
        (rows + [actions]).forEach { controls.addArrangedSubview($0) }
        controls.axis = .vertical
        controls.spacing = 14
        controls.setCustomSpacing(18, after: rows[rows.count - 1])
        controls.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(controls)
        NSLayoutConstraint.activate([
            actions.heightAnchor.constraint(greaterThanOrEqualToConstant: 60),
            periodControl.heightAnchor.constraint(greaterThanOrEqualToConstant: 34),
        ])
        refreshKindChips()
    }

    /// The switch that sends a pass along with the card, for an owner who has one to give. It is off every time.
    private func makePassRow() -> UIView? {
        guard let words = MidgarPassCompanion.words else { return nil }
        let title = UILabel()
        title.text = words.title
        title.font = linkLabel.font
        title.textColor = linkLabel.textColor
        let detail = UILabel()
        detail.text = words.detail
        detail.font = .scaled(.footnote, size: 12, weight: .regular, maxSize: 17)
        detail.textColor = UIColor.white.withAlphaComponent(0.6)
        for label in [title, detail] {
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
        }
        passSwitch.onTintColor = linkSwitch.onTintColor
        passSwitch.accessibilityLabel = words.title
        passSwitch.accessibilityHint = words.detail
        passSwitch.accessibilityIdentifier = "chartShare.pass"
        passSwitch.addAction(UIAction { [weak self] _ in self?.selection.selectionChanged() }, for: .valueChanged)
        passSwitch.setContentCompressionResistancePriority(.required, for: .vertical)
        let text = UIStackView(arrangedSubviews: [title, detail])
        text.axis = .vertical
        text.spacing = 2
        let row = UIStackView(arrangedSubviews: [text, passSwitch])
        row.alignment = .center
        row.spacing = 12
        return row
    }

    private func makeChip(for option: ChartShareKind) -> UIButton {
        var config = UIButton.Configuration.filled()
        config.title = option.displayName
        config.titleLineBreakMode = .byTruncatingTail
        config.image = UIImage(systemName: option.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        config.imagePadding = 6
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var updated = attributes
            updated.font = .scaled(.subheadline, size: 14, weight: .semibold, maxSize: 18)
            return updated
        }
        let button = UIButton(configuration: config)
        button.accessibilityIdentifier = "chartShare.kind.\(option.rawValue)"
        button.addAction(UIAction { [weak self] _ in self?.select(kind: option) }, for: .touchUpInside)
        return button
    }

    private func refreshKindChips() {
        for (option, button) in kindButtons {
            let selected = option == kind
            button.configuration?.baseBackgroundColor = selected ? .white : UIColor.white.withAlphaComponent(0.12)
            button.configuration?.baseForegroundColor = selected ? .black : .white
            button.accessibilityTraits = selected ? [.button, .selected] : .button
        }
        revealSelectedChip()
    }

    /// Scrolls the kind row so the chosen chip is in view, after the row has laid out.
    private func revealSelectedChip() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let chip = kindButtons[kind] else { return }
            kindScroll.layoutIfNeeded()
            kindScroll.scrollRectToVisible(chip.frame.insetBy(dx: -20, dy: 0), animated: true)
        }
    }

    private func styleSegmented(_ control: UISegmentedControl) {
        control.selectedSegmentTintColor = UIColor.white.withAlphaComponent(0.9)
        control.backgroundColor = UIColor.white.withAlphaComponent(0.1)
        control.setTitleTextAttributes([.foregroundColor: UIColor.black, .font: UIFont.systemFont(ofSize: 13, weight: .bold)], for: .selected)
        control.setTitleTextAttributes([.foregroundColor: UIColor.white, .font: UIFont.systemFont(ofSize: 13, weight: .semibold)], for: .normal)
    }

    private func makeActionButton(title: String, systemImage: String, prominent: Bool, action: @escaping () -> Void) -> UIButton {
        var config = prominent ? UIButton.Configuration.filled() : UIButton.Configuration.gray()
        config.title = title
        config.image = UIImage(systemName: systemImage, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
        config.imagePlacement = .top
        config.imagePadding = 5
        config.cornerStyle = .large
        config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 6, bottom: 10, trailing: 6)
        config.baseBackgroundColor = prominent ? .white : UIColor.white.withAlphaComponent(0.14)
        config.baseForegroundColor = prominent ? .black : .white
        let button = WholeWordButton(configuration: config)
        button.titleFont = { .scaled(.subheadline, size: 14, weight: .semibold, maxSize: 20) }
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    /// Tall, the card sits above its controls and takes its height from what is left; wide, the card stands at the
    /// leading side at the full height and the controls move beside it.
    private func updateLayoutMode() {
        let wide = view.bounds.width > view.bounds.height * 1.05
        guard wide != isWideLayout else { return }
        isWideLayout = wide
        NSLayoutConstraint.deactivate(layoutConstraints)
        let safe = view.safeAreaLayoutGuide
        if wide {
            layoutConstraints = [
                cardShadow.topAnchor.constraint(equalTo: safe.topAnchor, constant: 58),
                cardShadow.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -20),
                cardShadow.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 40),
                controls.leadingAnchor.constraint(equalTo: cardShadow.trailingAnchor, constant: 36),
                controls.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -28),
                controls.centerYAnchor.constraint(equalTo: cardShadow.centerYAnchor),
                controls.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
            ]
        } else {
            let fill = cardShadow.heightAnchor.constraint(equalTo: safe.heightAnchor)
            fill.priority = .defaultLow - 1
            layoutConstraints = [
                cardShadow.topAnchor.constraint(equalTo: safe.topAnchor, constant: 56),
                cardShadow.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
                cardShadow.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -40),
                cardShadow.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
                cardShadow.bottomAnchor.constraint(lessThanOrEqualTo: controls.topAnchor, constant: -18),
                fill,
                controls.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 20),
                controls.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -20),
                controls.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -12),
                controls.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            ]
        }
        NSLayoutConstraint.activate(layoutConstraints)
    }

    private func updateFormatAspect() {
        cardAspect?.isActive = false
        let size = format.canvasSize
        cardAspect = cardShadow.widthAnchor.constraint(equalTo: cardShadow.heightAnchor, multiplier: size.width / size.height)
        cardAspect?.isActive = true
    }

    private var request: ChartShareRequest {
        ChartShareRequest(period: period, kind: kind, format: format, themeIndex: themeIndex)
    }

    /// Puts the card for the current choices on screen: at once when it was drawn before, otherwise after the
    /// session draws it, with a spinner only if that takes long enough to notice. A later choice wins over a card
    /// still being drawn for an earlier one.
    private func show(animated: Bool) {
        showGeneration += 1
        let generation = showGeneration
        let wanted = request
        if let ready = session.cachedCard(for: wanted), let data, data.period == period {
            present(ready, data: data, animated: animated)
            session.prefetch(around: wanted)
            return
        }
        let spinnerDelay = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard let self, !Task.isCancelled, generation == showGeneration else { return }
            spinner.startAnimating()
            UIView.animate(withDuration: 0.2) { self.cardView.alpha = 0.55 }
        }
        Task { [weak self] in
            guard let self else { return }
            let data = await session.data(for: wanted.period)
            let themes = await session.themes(for: wanted.period)
            guard generation == showGeneration else { return }
            self.data = data
            if self.themes.map(\.name) != themes.map(\.name) || self.themes.first?.accent != themes.first?.accent {
                self.themes = themes
                rebuildThemeRow()
            }
            guard wanted.kind.hasContent(in: data) else {
                spinnerDelay.cancel()
                showEmpty(for: data)
                return
            }
            let image = await session.card(for: wanted)
            spinnerDelay.cancel()
            guard generation == showGeneration else { return }
            guard let image else {
                showEmpty(for: data)
                return
            }
            present(image, data: data, animated: animated)
            session.prefetch(around: wanted)
        }
    }

    private func present(_ image: UIImage, data: RecapData, animated: Bool) {
        spinner.stopAnimating()
        emptyLabel.isHidden = true
        setActionsEnabled(true)
        cardView.accessibilityLabel = ChartShareText.caption(kind: kind, data: data)
        prefetchShortLink(data: data)
        let apply = {
            self.cardView.image = image
            self.cardView.alpha = 1
            self.backdrop.image = image
        }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            apply()
            return
        }
        UIView.transition(with: cardView, duration: 0.22, options: [.transitionCrossDissolve, .allowUserInteraction], animations: apply)
        UIView.transition(with: backdrop, duration: 0.45, options: .transitionCrossDissolve, animations: {})
    }

    private func showEmpty(for data: RecapData) {
        spinner.stopAnimating()
        cardView.image = nil
        cardView.alpha = 1
        emptyLabel.text = data.hasContent
            ? String(localized: "\(data.period.shareTitle) \u{00B7} \(kind.displayName): nothing to show. Try a longer period.")
            : String(localized: "\(data.period.shareTitle): no plays yet. Play some music, or pick a longer period.")
        emptyLabel.isHidden = false
        setActionsEnabled(false)
    }

    private func setActionsEnabled(_ enabled: Bool) {
        [shareButton, storiesButton, saveButton].forEach { $0?.isEnabled = enabled }
    }

    private func rebuildThemeRow() {
        themeRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        themeIndex = min(themeIndex, max(themes.count - 1, 0))
        for (index, theme) in themes.enumerated() {
            let dot = UIButton(type: .custom)
            dot.backgroundColor = theme.accent
            dot.layer.cornerRadius = 13
            dot.layer.borderColor = UIColor.white.cgColor
            dot.layer.borderWidth = index == themeIndex ? 2.5 : 0
            dot.accessibilityLabel = theme.name
            dot.accessibilityTraits = index == themeIndex ? [.button, .selected] : .button
            dot.addAction(UIAction { [weak self] _ in self?.select(themeAt: index) }, for: .touchUpInside)
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: 26),
                dot.heightAnchor.constraint(equalToConstant: 26),
            ])
            themeRow.addArrangedSubview(dot)
        }
    }

    private func select(kind option: ChartShareKind) {
        guard option != kind else { return }
        selection.selectionChanged()
        kind = option
        refreshKindChips()
        show(animated: true)
    }

    private func select(themeAt index: Int) {
        guard index != themeIndex else { return }
        selection.selectionChanged()
        themeIndex = index
        for (position, dot) in themeRow.arrangedSubviews.enumerated() {
            dot.layer.borderWidth = position == index ? 2.5 : 0
            dot.accessibilityTraits = position == index ? [.button, .selected] : .button
        }
        show(animated: true)
    }

    private func periodChanged() {
        let periods = ChartPeriod.allCases
        guard periods.indices.contains(periodControl.selectedSegmentIndex) else { return }
        selection.selectionChanged()
        period = periods[periodControl.selectedSegmentIndex]
        periodControl.accessibilityValue = period.shareTitle
        show(animated: true)
    }

    private func formatChanged() {
        selection.selectionChanged()
        format = formatControl.selectedSegmentIndex == 1 ? .post : .story
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.3, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0) {
            self.updateFormatAspect()
            self.view.layoutIfNeeded()
        }
        show(animated: true)
    }

    @objc private func cardSwiped(_ gesture: UISwipeGestureRecognizer) {
        let kinds = ChartShareKind.allCases
        guard let position = kinds.firstIndex(of: kind) else { return }
        let step = gesture.direction == .left ? 1 : -1
        let next = (position + step + kinds.count) % kinds.count
        select(kind: kinds[next])
    }

    private var currentCard: UIImage? {
        session.cachedCard(for: request) ?? cardView.image
    }

    private func shareCard() {
        guard let image = currentCard, let data, let png = image.pngData(),
              let fileURL = ChartCardActivityItem.write(png, named: ChartShareText.fileName(kind: kind, period: period))
        else { return }
        impactMedium.impactOccurred()
        let card = ChartCardActivityItem(fileURL: fileURL, preview: image, title: ChartShareText.caption(kind: kind, data: data))
        let long = linkSwitch.isOn ? ChartShareText.link(kind: kind, data: data) : nil
        shareButton.isEnabled = false
        let sendsPass = passSwitch.isOn
        Task { [weak self] in
            var link: URL?
            if let long { link = await ChartShortLinks.shared.url(for: long) }
            var pass: MidgarPassCompanion?
            do {
                if sendsPass { pass = try await MidgarPassCompanion.make() }
            } catch {
                self?.passFailed(error)
                return
            }
            guard let self else {
                await pass?.takeBack()
                return
            }
            shareButton.isEnabled = true
            presentShareSheet(items: [card] + (link.map { [ChartLinkActivityItem(url: $0)] } ?? []) + (pass.map { [$0.item] } ?? []), with: pass)
        }
    }

    /// Asks for the card's short link while it is on screen, so Share opens at once.
    private func prefetchShortLink(data: RecapData) {
        guard linkSwitch.isOn, let long = ChartShareText.link(kind: kind, data: data) else { return }
        Task { _ = await ChartShortLinks.shared.url(for: long) }
    }

    /// Says why there is no pass and leaves the card where it is, to be sent without one or tried again.
    private func passFailed(_ error: any Error) {
        shareButton.isEnabled = true
        notification.notificationOccurred(.error)
        ToastView.show(error.localizedDescription, in: view, style: .error)
    }

    /// Shows the share sheet. A pass that goes along comes back to its owner when nothing was sent, and is spent once
    /// it was, so the switch is off again.
    private func presentShareSheet(items: [Any], with pass: MidgarPassCompanion? = nil) {
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        sheet.completionWithItemsHandler = { [weak self] activity, completed, _, _ in
            if let pass, !completed { Task { await pass.takeBack() } }
            guard completed, let self else { return }
            passSwitch.setOn(false, animated: true)
            passRow?.isHidden = MidgarPassCompanion.words == nil
            notification.notificationOccurred(.success)
            MidgarLog.info("Chart card shared: \(kind.rawValue) \(period.rawValue) to \(activity?.rawValue ?? "unknown")", category: .ui)
            ReviewPrompt.note(.good(.advocacy), from: self)
        }
        sheet.anchorPopover(at: shareButton, fallback: view)
        present(sheet, animated: true)
    }

    private func shareToStories() {
        guard let image = currentCard, let png = image.pngData() else { return }
        let source = Bundle.main.bundleIdentifier ?? "com.midgarcorp.flaccy"
        guard let url = URL(string: "instagram-stories://share?source_application=\(source)"), UIApplication.shared.canOpenURL(url) else {
            shareCard()
            return
        }
        impactMedium.impactOccurred()
        UIPasteboard.general.setItems(
            [["com.instagram.sharedSticker.backgroundImage": png]],
            options: [.expirationDate: Date().addingTimeInterval(300)]
        )
        UIApplication.shared.open(url)
        MidgarLog.info("Chart card sent to Instagram Stories: \(kind.rawValue) \(period.rawValue)", category: .ui)
    }

    /// Adds the card to Photos as the PNG it was drawn as. Asks only for add-only access, and names the way back when
    /// the person said no before.
    private func saveToPhotos() {
        guard let image = currentCard, let png = image.pngData() else { return }
        impactLight.impactOccurred()
        Task { [weak self] in
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard let self else { return }
            guard status == .authorized || status == .limited else {
                ToastView.show(
                    String(localized: "Couldn't save the card — Flaccy may not add to Photos. Allow it in Settings → Privacy & Security → Photos."),
                    in: view, style: .error
                )
                notification.notificationOccurred(.error)
                return
            }
            do {
                try await Self.addToLibrary(png)
                notification.notificationOccurred(.success)
                ToastView.show(String(localized: "Saved to Photos"), in: view, style: .success)
                ReviewPrompt.note(.good(.advocacy), from: self)
            } catch {
                MidgarLog.error("Chart card save to Photos failed: \(error.localizedDescription)", category: .ui)
                notification.notificationOccurred(.error)
                ToastView.show(String(localized: "Couldn't save the card — Photos refused it. Try again, or use Share → Save Image."), in: view, style: .error)
            }
        }
    }

    /// Adds the card's bytes to the library. Nonisolated because Photos runs the change block on a queue of its own: a
    /// block written in this main actor class would be main actor isolated, and Swift 6 stops the app the moment Photos
    /// calls it.
    nonisolated private static func addToLibrary(_ png: Data) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: png, options: nil)
        }
    }
}
