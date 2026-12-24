import MidgarCore
import UIKit

/// The Flaccy Server step of the welcome: why it is worth running, then the computer and this device on one network and
/// three numbered steps that follow the computer the music lives on, ending in the camera. Scanning connects at once; the
/// person never types an address unless they ask to.
final class ServerSetupGuideViewController: UIViewController {

    var onConnected: (() -> Void)?

    /// The pinned footer stops growing at these sizes, so at the accessibility text sizes the guide above it keeps
    /// most of the screen.
    private static let footerMaxSize: CGFloat = 28
    private static let footerNoteMaxSize: CGFloat = 22

    private let scrollView = UIScrollView()
    private let steps = UIStackView()
    private let platformControl: FittingSegmentedControl
    private let pathView = ServerSetupPathView()
    private let impact = UIImpactFeedbackGenerator(style: .light)
    private var platform: ServerSetupCopy.Platform = .mac

    init() {
        platformControl = FittingSegmentedControl(items: ServerSetupCopy.Platform.allCases.map(\.title))
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Presents the guide in its own stack with a close button, gone again once the server is connected.
    static func presentClosable(from presenter: UIViewController) {
        let guide = ServerSetupGuideViewController()
        let navigation = UINavigationController(rootViewController: guide)
        guide.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak navigation] _ in
            navigation?.dismiss(animated: true)
        })
        guide.onConnected = { [weak navigation] in navigation?.dismiss(animated: true) }
        presenter.present(navigation, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .flaccyGroupedBackground
        navigationItem.title = String(localized: "Set Up Flaccy Server")
        navigationItem.largeTitleDisplayMode = .never
        buildContent()
        MidgarLog.info("Welcome: Flaccy Server step shown", category: .ui)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        LocalNetworkAccess.requestIfNeeded()
        pathView.setAnimating(true)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        pathView.setAnimating(false)
    }

    private func buildContent() {
        let pitch = ServerPitchView()
        let how = WelcomeViewController.label(WelcomeCopy.howTitle, style: .title2, weight: .bold)
        how.accessibilityTraits = .header

        platformControl.selectedSegmentIndex = platform.rawValue
        platformControl.accessibilityIdentifier = "welcome.guide.platform"
        platformControl.addAction(UIAction { [weak self] _ in self?.platformChanged() }, for: .valueChanged)
        let caption = WelcomeViewController.label(ServerSetupCopy.platformCaption, style: .footnote, color: .flaccySecondaryLabel)
        let picker = UIStackView(arrangedSubviews: [caption, platformControl])
        picker.axis = .vertical
        picker.spacing = 8

        steps.axis = .vertical
        steps.spacing = 0

        let away = makeAwayCard()
        let guide = makeGuideLink()
        let note = WelcomeViewController.label(WelcomeCopy.proNote, style: .footnote, color: .flaccySecondaryLabel)

        let stack = UIStackView(arrangedSubviews: [pitch, how, pathView, picker, steps, away, guide, note])
        stack.axis = .vertical
        stack.spacing = 24
        stack.setCustomSpacing(36, after: pitch)
        stack.setCustomSpacing(18, after: how)
        stack.setCustomSpacing(22, after: pathView)
        stack.setCustomSpacing(10, after: picker)
        stack.setCustomSpacing(20, after: steps)
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 20, bottom: 28, trailing: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false

        rebuildSteps(animated: false)

        let footer = makeFooter()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        view.addSubview(scrollView)
        view.addSubview(footer)
        scrollView.addSubview(stack)
        let readable = stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)
        readable.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: footer.topAnchor),
            footer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: scrollView.frameLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: scrollView.frameLayoutGuide.trailingAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 600),
            readable,
        ])
    }

    private func makeFooter() -> UIView {
        let scan = Self.button(WelcomeCopy.scan, symbol: "qrcode.viewfinder", style: .filled())
        scan.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.scaled(.headline, size: 17, weight: .semibold, maxSize: Self.footerMaxSize)
            return attributes
        }
        scan.configuration?.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
            font: .scaled(.headline, size: 17, weight: .semibold, maxSize: Self.footerMaxSize)
        )
        scan.accessibilityIdentifier = "welcome.guide.scan"
        scan.addAction(UIAction { [weak self] _ in self?.openAddServer(scanning: true) }, for: .touchUpInside)

        var typeConfiguration = UIButton.Configuration.plain()
        typeConfiguration.title = WelcomeCopy.typeInstead
        typeConfiguration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.scaled(.subheadline, size: 15, weight: .regular, maxSize: Self.footerNoteMaxSize)
            return attributes
        }
        let type = UIButton(configuration: typeConfiguration)
        type.accessibilityIdentifier = "welcome.guide.type"
        type.addAction(UIAction { [weak self] _ in self?.openAddServer(scanning: false) }, for: .touchUpInside)

        let buttons = UIStackView(arrangedSubviews: [scan, type])
        buttons.axis = .vertical
        buttons.spacing = 2
        buttons.translatesAutoresizingMaskIntoConstraints = false

        let footer = UIView()
        footer.translatesAutoresizingMaskIntoConstraints = false
        footer.backgroundColor = .flaccyGroupedBackground
        footer.layoutMargins = UIEdgeInsets(top: 0, left: 20, bottom: 0, right: 20)
        let hairline = HairlineView(color: .flaccySeparator)
        footer.addSubview(hairline)
        footer.addSubview(buttons)
        NSLayoutConstraint.activate([
            hairline.topAnchor.constraint(equalTo: footer.topAnchor),
            hairline.leadingAnchor.constraint(equalTo: footer.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            buttons.topAnchor.constraint(equalTo: footer.topAnchor, constant: 10),
            buttons.leadingAnchor.constraint(equalTo: footer.layoutMarginsGuide.leadingAnchor),
            buttons.trailingAnchor.constraint(equalTo: footer.layoutMarginsGuide.trailingAnchor),
            buttons.bottomAnchor.constraint(equalTo: footer.safeAreaLayoutGuide.bottomAnchor, constant: -6),
            buttons.widthAnchor.constraint(lessThanOrEqualToConstant: 600),
            buttons.centerXAnchor.constraint(equalTo: footer.centerXAnchor),
        ])
        return footer
    }

    private func makeAwayCard() -> UIView {
        let symbol = UIImageView(image: UIImage(
            systemName: "globe.americas", withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)
        ))
        symbol.tintColor = .tintColor
        symbol.setContentHuggingPriority(.required, for: .horizontal)
        symbol.widthAnchor.constraint(equalToConstant: 28).isActive = true

        let title = WelcomeViewController.label(WelcomeCopy.awayTitle, style: .headline)
        title.accessibilityTraits = .header
        let detail = WelcomeViewController.label(WelcomeCopy.awayDetail, style: .subheadline, color: .flaccySecondaryLabel)
        let tailscale = Self.button(WelcomeCopy.getTailscale, symbol: "arrow.up.forward.app", style: .gray())
        tailscale.accessibilityIdentifier = "welcome.guide.tailscale"
        tailscale.addAction(UIAction { [weak self] _ in
            self?.impact.impactOccurred()
            AddFlaccyServerViewController.openTailscale()
        }, for: .touchUpInside)

        let text = UIStackView(arrangedSubviews: [title, detail, tailscale])
        text.axis = .vertical
        text.alignment = .leading
        text.spacing = 6
        text.setCustomSpacing(12, after: detail)
        let row = UIStackView(arrangedSubviews: [symbol, text])
        row.alignment = .top
        row.spacing = 14
        row.translatesAutoresizingMaskIntoConstraints = false

        let card = UIView()
        card.backgroundColor = .flaccySecondaryGroupedBackground
        card.layer.themedCornerRadius = 18
        card.layer.cornerCurve = .continuous
        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 18),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -18),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
        ])
        return card
    }

    private func makeGuideLink() -> UIView {
        var configuration = UIButton.Configuration.plain()
        configuration.title = ServerSetupCopy.fullGuide
        configuration.image = UIImage(systemName: "book")
        configuration.imagePadding = 8
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0)
        let link = UIButton(configuration: configuration)
        link.contentHorizontalAlignment = .leading
        link.accessibilityIdentifier = "welcome.guide.full"
        link.addAction(UIAction { [weak self] _ in
            self?.impact.impactOccurred()
            UIApplication.shared.open(WelcomeCopy.setupGuideURL)
        }, for: .touchUpInside)
        return link
    }

    private func rebuildSteps(animated: Bool) {
        let rebuild = { [weak self] in
            guard let self else { return }
            steps.arrangedSubviews.forEach { $0.removeFromSuperview() }
            let build: [(title: String, detail: String, command: String?)] = [
                (WelcomeCopy.stepServerTitle, platform.stepOneDetail, platform.stepOneCommand),
                (ServerSetupCopy.stepTwoTitle, platform.stepTwoDetail, platform.stepTwoCommand),
                (WelcomeCopy.stepScanTitle, WelcomeCopy.stepScanDetail, nil),
            ]
            for (index, step) in build.enumerated() {
                if index > 0 { steps.addArrangedSubview(makeConnector()) }
                let card = ServerSetupStepCard(
                    number: index + 1, title: step.title, detail: step.detail, command: step.command,
                    actions: index == 0 ? [makeSendButton()] : []
                )
                card.accessibilityIdentifier = "welcome.guide.step\(index + 1)"
                steps.addArrangedSubview(card)
            }
        }
        guard animated else {
            rebuild()
            return
        }
        UIView.transition(with: steps, duration: 0.25, options: [.transitionCrossDissolve, .allowAnimatedContent]) {
            rebuild()
        }
    }

    private func makeConnector() -> UIView {
        let container = UIView()
        container.isAccessibilityElement = false
        let line = UIView()
        line.backgroundColor = UIColor.tintColor.withAlphaComponent(0.25)
        line.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(line)
        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 12),
            line.widthAnchor.constraint(equalToConstant: 2),
            line.topAnchor.constraint(equalTo: container.topAnchor),
            line.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            line.leadingAnchor.constraint(
                equalTo: container.leadingAnchor,
                constant: ServerSetupStepCard.inset + ServerSetupStepCard.badgeSize / 2 - 1
            ),
        ])
        return container
    }

    private func makeSendButton() -> UIView {
        let send = Self.button(WelcomeCopy.sendGuide, symbol: "square.and.arrow.up", style: .gray())
        send.accessibilityIdentifier = "welcome.guide.send"
        send.addAction(UIAction { [weak self, weak send] _ in self?.shareGuide(from: send) }, for: .touchUpInside)
        return send
    }

    private func platformChanged() {
        guard let chosen = ServerSetupCopy.Platform(rawValue: platformControl.selectedSegmentIndex) else { return }
        impact.impactOccurred()
        platform = chosen
        MidgarLog.info("Welcome: server guide follows a \(chosen) server", category: .ui)
        rebuildSteps(animated: true)
        bringStepsIntoView()
    }

    /// A new computer rewrites the steps under the picker, so the page follows them instead of leaving the
    /// person above the change.
    private func bringStepsIntoView() {
        view.layoutIfNeeded()
        let frame = steps.convert(steps.bounds, to: scrollView)
        let top = max(frame.minY - 12, -scrollView.adjustedContentInset.top)
        guard abs(scrollView.contentOffset.y - top) > 4 else { return }
        scrollView.setContentOffset(CGPoint(x: 0, y: top), animated: true)
    }

    private func openAddServer(scanning: Bool) {
        impact.impactOccurred()
        let add = AddFlaccyServerViewController()
        add.opensScannerOnAppear = scanning
        add.onFinish = { [weak self] in
            guard let self else { return }
            if let onConnected { onConnected() } else { navigationController?.popToRootViewController(animated: true) }
        }
        navigationController?.pushViewController(add, animated: true)
    }

    /// The guide's address goes to the computer by AirDrop, Messages or Mail, so the person opens it where the
    /// commands run.
    private func shareGuide(from source: UIView?) {
        impact.impactOccurred()
        let share = UIActivityViewController(
            activityItems: [WelcomeCopy.sendGuideMessage, WelcomeCopy.setupGuideURL], applicationActivities: nil
        )
        share.popoverPresentationController?.sourceView = source
        present(share, animated: true)
    }

    private static func button(_ title: String, symbol: String, style: UIButton.Configuration) -> UIButton {
        var configuration = style
        configuration.title = title
        configuration.image = UIImage(systemName: symbol)
        configuration.imagePadding = 8
        configuration.cornerStyle = .large
        configuration.buttonSize = .large
        return UIButton(configuration: configuration)
    }
}
