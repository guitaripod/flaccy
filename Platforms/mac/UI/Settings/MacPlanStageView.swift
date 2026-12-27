import AppKit
import MidgarStage

/// Settings → General's plan on the stage the paywall stands on: the listener's most played covers hung as a hand of
/// cards, lit by their own colours across the whole card, with the plan's name, headline and sentence under them. It is
/// dark in either appearance, as a stage is. The light draws only while the pane is on screen, and reads the music's
/// level only while a song plays and something already measures it.
final class MacPlanStageView: NSView {

    private let backdrop = AmbientBackdropView()
    private let hero = MidgarHeroView(label: "Settings plan", look: PaywallHeroStage.sidebarLook)
    private lazy var meter = PaywallHeroMeter { [weak self] energy in self?.hero.energy = energy }
    private let captionLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let bodyLabel = NSTextField(wrappingLabelWithString: "")
    private var lastState: EntitlementState?
    private var hangsCovers = false
    private var albumsOnStage: [String: PaywallCover.Art] = [:]

    private static let paletteSeed = PaywallViewController.paletteSeed
    private static let stageHeight: CGFloat = 190
    private static let corner: CGFloat = 16

    init() {
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = Self.corner
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.black.cgColor
        build()
        backdrop.apply(ArtworkPaletteExtractor.fallbackPalette(seed: Self.paletteSeed), animated: false)
        Task { [weak self] in await self?.hangCovers() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { meter.stop() } else { meter.start() }
    }

    /// The plate it is laid on stacks its rows at their own widths; the stage takes the plate's whole width.
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        guard let superview else { return }
        widthAnchor.constraint(equalTo: superview.widthAnchor).isActive = true
    }

    override func layout() {
        super.layout()
        let below = max(bounds.height - Self.stageHeight, 0)
        let bleed = NSEdgeInsets(top: 0, left: 0, bottom: below, right: 0)
        if hero.bleed.bottom != bleed.bottom { hero.bleed = bleed }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard hangsCovers, hero.frame.contains(point) else { return super.mouseDown(with: event) }
        hero.advance()
    }

    /// Shows the plan for `state`, with `sentence` naming the days left or the price while there is something to buy.
    /// A purchase made while the pane is open lights the stage up.
    func show(state: EntitlementState, sentence: String?, subscriptionRenews: Bool) {
        let words = Self.words(for: state, sentence: sentence, subscriptionRenews: subscriptionRenews)
        captionLabel.attributedStringValue = NSAttributedString(
            string: words.name.localizedUppercase,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .bold),
                .foregroundColor: NSColor.white.withAlphaComponent(0.7),
                .kern: 2,
            ]
        )
        titleLabel.stringValue = words.title
        bodyLabel.stringValue = words.body
        bodyLabel.isHidden = words.body.isEmpty
        setAccessibilityLabel([words.name, words.title, words.body].filter { !$0.isEmpty }.joined(separator: ". "))
        if let lastState, !lastState.isPurchased, state.isPurchased { hero.celebrate() }
        lastState = state
    }

    /// The plan's name over the headline, the headline on one line, and the sentence under it, as the iPhone's plan
    /// page says them.
    static func words(
        for state: EntitlementState, sentence: String?, subscriptionRenews: Bool
    ) -> (name: String, title: String, body: String) {
        switch state {
        case .purchased(.lifetime):
            (String(localized: "Lifetime member"), String(localized: "Own your music. Forever."), PaywallCopy.ownerLine(subscriptionRenews: subscriptionRenews))
        case .purchased(let plan):
            (String(localized: "Flaccy Pro"), String(localized: "Flaccy Pro is active. Thank you."), PaywallCopy.subscriberLine(plan))
        case .trialNotStarted, .trial, .expired, .secondLookReady:
            (String(localized: "Flaccy Lifetime"), String(localized: "Own your music. Forever."), sentence ?? PaywallCopy.subhead)
        }
    }

    private func build() {
        hero.surface = .dark
        hero.onFront = { [weak self] _ in self?.tintByFront() }
        captionLabel.alignment = .center
        titleLabel.font = .systemFont(ofSize: 22, weight: .heavy)
        titleLabel.textColor = .white
        titleLabel.alignment = .center
        bodyLabel.font = .systemFont(ofSize: 13, weight: .medium)
        bodyLabel.textColor = NSColor.white.withAlphaComponent(0.74)
        bodyLabel.alignment = .center
        let text = NSStackView(views: [captionLabel, titleLabel, bodyLabel])
        text.orientation = .vertical
        text.alignment = .centerX
        text.spacing = 6
        text.setCustomSpacing(4, after: captionLabel)
        for view in [backdrop, hero, text] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),
            hero.topAnchor.constraint(equalTo: topAnchor),
            hero.leadingAnchor.constraint(equalTo: leadingAnchor),
            hero.trailingAnchor.constraint(equalTo: trailingAnchor),
            hero.heightAnchor.constraint(equalToConstant: Self.stageHeight),
            text.topAnchor.constraint(equalTo: hero.bottomAnchor, constant: 2),
            text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            text.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20),
            titleLabel.widthAnchor.constraint(equalTo: text.widthAnchor),
            bodyLabel.widthAnchor.constraint(equalTo: text.widthAnchor),
        ])
    }

    /// The listener's most played covers on the stage, the front one's colours behind them. A library with no art
    /// hangs Flaccy's waveform in the paywall's palette.
    private func hangCovers() async {
        let hand = await PaywallCover.loadHand()
        guard !hand.isEmpty else {
            hero.show(PaywallHeroStage.waveform)
            return
        }
        hangsCovers = true
        albumsOnStage = Dictionary(hand.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        hero.show(PaywallHeroStage.cards(from: hand))
        tint(by: hand.first)
    }

    private func tintByFront() {
        tint(by: hero.front.flatMap { albumsOnStage[$0] })
    }

    /// Washes the card behind the stage in `cover`'s colours, read once per cover and kept.
    private func tint(by cover: PaywallCover.Art?) {
        guard let cover else { return }
        let image = NSImage(cgImage: cover.image, size: NSSize(width: cover.image.width, height: cover.image.height))
        ArtworkPaletteExtractor.palette(for: image, cacheKey: cover.key, fallbackSeed: Self.paletteSeed) { [weak self] palette in
            self?.backdrop.apply(palette, animated: true)
        }
    }
}
