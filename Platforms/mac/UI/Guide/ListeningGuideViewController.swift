import AppKit
import MidgarCore

/// The audio-quality explainer rebuilt for desktop: the six fact cards from
/// the shared ListeningGuideContent in a scrollable glass layout, reordered so
/// the wired-DAC card leads — on a Mac the wired-lossless story is the pitch,
/// not the caveat. Source links open in the browser.
final class ListeningGuideViewController: NSViewController {

    private let backdrop = AmbientBackdropView()
    private let scrollView = NSScrollView()
    private let documentView = FlippedView()
    private let contentStack = NSStackView()
    private var cardViews: [Int: NSView] = [:]
    private var focusObserver: NSObjectProtocol?

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true

        backdrop.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(backdrop)

        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 16
        buildContent()

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(contentStack)
        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: root.topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            backdrop.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            contentStack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 28),
            contentStack.centerXAnchor.constraint(equalTo: documentView.centerXAnchor),
            contentStack.widthAnchor.constraint(lessThanOrEqualToConstant: 680),
            contentStack.leadingAnchor.constraint(greaterThanOrEqualTo: documentView.leadingAnchor, constant: 28),
            contentStack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -36),
        ])
        let preferredWidth = contentStack.widthAnchor.constraint(equalTo: documentView.widthAnchor, constant: -56)
        preferredWidth.priority = NSLayoutConstraint.Priority(490)
        preferredWidth.isActive = true

        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        backdrop.apply(ArtworkPaletteExtractor.fallbackPalette(seed: "listening-guide"), animated: false)
        focusObserver = NotificationCenter.default.addObserver(
            forName: ListeningGuideFocus.didRequest, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scrollToPendingCard() }
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        scrollToPendingCard()
    }

    /// Scrolls to the top or to the card Settings asked for, if it asked, and forgets the request.
    private func scrollToPendingCard() {
        guard view.window != nil, let request = ListeningGuideFocus.pending else { return }
        ListeningGuideFocus.pending = nil
        view.layoutSubtreeIfNeeded()
        let clip = scrollView.contentView
        let insets = clip.contentInsets
        let minY = -insets.top
        let maxY = max(minY, documentView.frame.height - clip.bounds.height + insets.bottom)
        var target = minY
        if case .card(let index) = request, let card = cardViews[index] {
            target = card.convert(card.bounds, to: documentView).minY - insets.top - 16
        }
        clip.scroll(to: NSPoint(x: 0, y: min(max(target, minY), maxY)))
        scrollView.reflectScrolledClipView(clip)
    }

    deinit {
        MidgarLog.info("ListeningGuideViewController deinit", category: .ui)
    }

    private func buildContent() {
        let caption = NSTextField(labelWithString: ListeningGuideContent.caption.localizedUppercase)
        caption.font = .systemFont(ofSize: 11, weight: .bold)
        caption.textColor = MacColors.secondaryLabel

        let headline = NSTextField(labelWithString: ListeningGuideContent.headline)
        headline.font = .systemFont(ofSize: 28, weight: .heavy)
        headline.textColor = MacColors.primaryLabel

        let intro = NSTextField(wrappingLabelWithString: ListeningGuideContent.intro)
        intro.font = .systemFont(ofSize: 13)
        intro.textColor = MacColors.secondaryLabel

        contentStack.addArrangedSubview(caption)
        contentStack.setCustomSpacing(2, after: caption)
        contentStack.addArrangedSubview(headline)
        contentStack.setCustomSpacing(6, after: headline)
        contentStack.addArrangedSubview(intro)
        intro.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
        contentStack.setCustomSpacing(22, after: intro)

        let cards = ListeningGuideContent.cards
        for index in desktopCardOrder() {
            let view = makeCard(cards[index])
            cardViews[index] = view
            contentStack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
        }
    }

    /// Desktop reorder: lead with "When FLAC is worth it" — the wired-DAC
    /// story is the reason this app exists on a Mac.
    private func desktopCardOrder() -> [Int] {
        let cards = ListeningGuideContent.cards
        var order = Array(cards.indices)
        guard let wiredIndex = cards.firstIndex(where: { $0.symbolName == "cable.connector" }) else {
            return order
        }
        order.remove(at: wiredIndex)
        order.insert(wiredIndex, at: 0)
        return order
    }

    private func makeCard(_ card: ListeningGuideCard) -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)

        let icon = NSImageView(image: NSImage(
            systemSymbolName: card.symbolName, accessibilityDescription: nil
        ) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 16, weight: .semibold)
        icon.contentTintColor = MacColors.lossless

        let title = NSTextField(labelWithString: card.title)
        title.font = .systemFont(ofSize: 17, weight: .bold)
        title.textColor = MacColors.primaryLabel
        title.wrap(atMost: 3)

        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let header = NSStackView(views: [icon, title])
        header.orientation = .horizontal
        header.spacing = 10
        header.alignment = .centerY
        stack.addArrangedSubview(header)
        header.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor, constant: -36).isActive = true

        let body = NSTextField(wrappingLabelWithString: card.body)
        body.font = .systemFont(ofSize: 13)
        body.textColor = MacColors.secondaryLabel
        stack.addArrangedSubview(body)
        body.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36).isActive = true

        if !card.bullets.isEmpty {
            if let bulletsCaption = card.bulletsCaption {
                stack.addArrangedSubview(captionLabel(bulletsCaption))
            }
            for bullet in card.bullets {
                let bulletLabel = NSTextField(wrappingLabelWithString: "•  \(bullet)")
                bulletLabel.font = .systemFont(ofSize: 12)
                bulletLabel.textColor = MacColors.secondaryLabel
                stack.addArrangedSubview(bulletLabel)
                bulletLabel.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36).isActive = true
            }
        }

        if let takeaway = card.takeaway {
            if let takeawayCaption = card.takeawayCaption {
                stack.addArrangedSubview(captionLabel(takeawayCaption))
            }
            let takeawayLabel = NSTextField(wrappingLabelWithString: takeaway)
            takeawayLabel.font = .systemFont(ofSize: 13, weight: .semibold)
            takeawayLabel.textColor = MacColors.lossless
            stack.addArrangedSubview(takeawayLabel)
            takeawayLabel.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36).isActive = true
        }

        if let sourceLabel = card.sourceLabel, let sourceURL = card.sourceURL {
            let link = NSButton(title: sourceLabel, target: self, action: #selector(openSource(_:)))
            link.bezelStyle = .inline
            link.font = .systemFont(ofSize: 11, weight: .medium)
            link.contentTintColor = NSColor.flaccySecondaryLabel
            objc_setAssociatedObject(link, &Self.sourceURLKey, sourceURL, .OBJC_ASSOCIATION_RETAIN)
            stack.addArrangedSubview(link)
        }

        return RecapCard.host(stack, cornerRadius: 20)
    }

    private func captionLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text.localizedUppercase)
        label.font = .systemFont(ofSize: 10, weight: .bold)
        label.textColor = MacColors.secondaryLabel
        return label
    }

    private static var sourceURLKey: UInt8 = 0

    @objc private func openSource(_ sender: NSButton) {
        guard let url = objc_getAssociatedObject(sender, &Self.sourceURLKey) as? URL else { return }
        NSWorkspace.shared.open(url)
        MidgarLog.info("Listening guide source opened: \(url.absoluteString)", category: .ui)
    }
}

/// How Settings opens the guide at one card: it leaves the card's index here, brings the guide
/// up in the main window and asks it to scroll, so the request lands whether the guide was
/// already showing or is built for it.
@MainActor
enum ListeningGuideFocus {
    enum Request {
        case top
        case card(Int)
    }

    static let didRequest = Notification.Name("flaccy.mac.focusGuideCard")
    static var pending: Request?

    /// Shows the guide in the main window, scrolled to `card` (an index into
    /// `ListeningGuideContent.cards`) or at its top when nil.
    static func open(card: Int?) {
        pending = card.map(Request.card) ?? .top
        (NSApp.delegate as? MacAppDelegate)?.showMainWindow()
        NotificationCenter.default.post(
            name: .flaccyShowSection, object: nil,
            userInfo: [SectionNotificationKey.section: SidebarSection.listeningGuide.rawValue]
        )
        NotificationCenter.default.post(name: didRequest, object: nil)
    }
}
