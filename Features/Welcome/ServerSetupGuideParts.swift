import MidgarCore
import UIKit

/// The picture at the top of the Flaccy Server guide: the computer and this device on one Wi-Fi, with dots
/// crossing the gap so the shape of the setup reads before a word of it does.
final class ServerSetupPathView: UIView {

    enum Metrics {
        static let tile: CGFloat = 72
        static let tileCorner: CGFloat = 18
        static let captionGap: CGFloat = 8
        static let endGap: CGFloat = 18
    }

    private let computer = EndpointTile(symbol: "desktopcomputer", caption: ServerSetupCopy.computerLabel)
    private let device = EndpointTile(symbol: DeviceKind.isPad ? "ipad" : "iphone", caption: ServerSetupCopy.deviceLabel)
    private let rail = WiFiRailView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityLabel = ServerSetupCopy.diagramDescription
        accessibilityTraits = .image
        for view in [computer, device, rail] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            computer.topAnchor.constraint(equalTo: topAnchor),
            computer.leadingAnchor.constraint(equalTo: leadingAnchor),
            device.topAnchor.constraint(equalTo: topAnchor),
            device.trailingAnchor.constraint(equalTo: trailingAnchor),
            computer.bottomAnchor.constraint(equalTo: bottomAnchor),
            device.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            rail.topAnchor.constraint(equalTo: topAnchor),
            rail.heightAnchor.constraint(equalToConstant: Metrics.tile),
            rail.leadingAnchor.constraint(equalTo: computer.trailingAnchor, constant: Metrics.endGap),
            rail.trailingAnchor.constraint(equalTo: device.leadingAnchor, constant: -Metrics.endGap),
            rail.widthAnchor.constraint(greaterThanOrEqualToConstant: 64),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The dots stop while the steps are being read, so the picture settles as the page scrolls past it.
    func setAnimating(_ animating: Bool) {
        rail.isAnimating = animating
    }
}

/// One end of the picture: the symbol of the machine on a rounded tile, its name underneath.
private final class EndpointTile: UIStackView {

    private let tile = UIView()

    init(symbol name: String, caption: String) {
        super.init(frame: .zero)
        axis = .vertical
        alignment = .center
        spacing = ServerSetupPathView.Metrics.captionGap
        tile.backgroundColor = .flaccySecondaryGroupedBackground
        tile.layer.themedCornerRadius = ServerSetupPathView.Metrics.tileCorner
        tile.layer.cornerCurve = .continuous
        let symbol = UIImageView(image: UIImage(
            systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 30, weight: .regular)
        ))
        symbol.tintColor = .tintColor
        symbol.contentMode = .scaleAspectFit
        symbol.isAccessibilityElement = false
        symbol.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(symbol)
        tile.translatesAutoresizingMaskIntoConstraints = false
        let label = UILabel()
        label.text = caption
        label.font = .preferredFont(forTextStyle: .caption1)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .flaccySecondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 1
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        addArrangedSubview(tile)
        addArrangedSubview(label)
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: ServerSetupPathView.Metrics.tile),
            tile.heightAnchor.constraint(equalToConstant: ServerSetupPathView.Metrics.tile),
            symbol.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            symbol.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// The span between the two machines: a dashed line that packets run along, and the network they meet on
/// named underneath.
private final class WiFiRailView: UIView {

    private let dashes = CAShapeLayer()
    private let dots = [CALayer(), CALayer()]
    private let pill = UIView()
    private let pillLabel = UILabel()
    private var lastSize: CGSize = .zero

    var isAnimating = true {
        didSet {
            guard isAnimating != oldValue else { return }
            restart()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = false
        layer.addSublayer(dashes)
        for dot in dots {
            dot.cornerRadius = 3
            dot.bounds = CGRect(x: 0, y: 0, width: 6, height: 6)
            dot.opacity = 0
            layer.addSublayer(dot)
        }
        pill.backgroundColor = .flaccySecondaryGroupedBackground
        pill.layer.themedCornerRadius = 13
        pill.translatesAutoresizingMaskIntoConstraints = false
        pillLabel.text = ServerSetupCopy.networkLabel
        pillLabel.font = .preferredFont(forTextStyle: .caption2)
        pillLabel.adjustsFontForContentSizeCategory = true
        pillLabel.textColor = .flaccySecondaryLabel
        let wifi = UIImageView(image: UIImage(
            systemName: "wifi", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        ))
        wifi.tintColor = .tintColor
        wifi.keepOwnWidth()
        let content = UIStackView(arrangedSubviews: [wifi, pillLabel])
        content.spacing = 4
        content.alignment = .center
        content.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(content)
        addSubview(pill)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: pill.topAnchor, constant: 4),
            content.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -4),
            content.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 9),
            content.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -9),
            pill.topAnchor.constraint(equalTo: centerYAnchor, constant: 8),
            pill.centerXAnchor.constraint(equalTo: centerXAnchor),
        ])
        registerForTraitChanges([UITraitUserInterfaceStyle.self, ThemeEpochTrait.self]) { (rail: WiFiRailView, _) in
            rail.applyColors()
        }
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let middle = bounds.midY.rounded()
        dashes.frame = bounds
        let line = UIBezierPath()
        line.move(to: CGPoint(x: 0, y: middle))
        line.addLine(to: CGPoint(x: bounds.width, y: middle))
        dashes.path = line.cgPath
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size
        restart()
    }

    private func applyColors() {
        dashes.strokeColor = UIColor.tintColor.withAlphaComponent(0.35).cgColor
        dashes.lineWidth = 2
        dashes.lineDashPattern = [3, 5]
        dashes.lineCap = .round
        dots.forEach { $0.backgroundColor = UIColor.tintColor.cgColor }
        restart()
    }

    private func restart() {
        dots.forEach { $0.removeAllAnimations() }
        guard isAnimating, bounds.width > 8, !UIAccessibility.isReduceMotionEnabled else {
            dots.forEach { $0.opacity = 0 }
            return
        }
        let leading = CGPoint(x: 3, y: bounds.midY.rounded())
        let trailing = CGPoint(x: bounds.width - 3, y: bounds.midY.rounded())
        let mirrors = effectiveUserInterfaceLayoutDirection == .rightToLeft
        for (index, dot) in dots.enumerated() {
            dot.position = mirrors ? trailing : leading
            let travel = CABasicAnimation(keyPath: "position")
            travel.preferredFrameRateRange = MidgarFrameRate.drift.range()
            travel.fromValue = mirrors ? trailing : leading
            travel.toValue = mirrors ? leading : trailing
            travel.duration = 2.2
            travel.repeatCount = .infinity
            travel.beginTime = CACurrentMediaTime() + Double(index) * 1.1
            travel.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.preferredFrameRateRange = MidgarFrameRate.ambient.range()
            fade.values = [0, 1, 1, 0]
            fade.keyTimes = [0, 0.15, 0.85, 1]
            fade.duration = travel.duration
            fade.repeatCount = .infinity
            fade.beginTime = travel.beginTime
            dot.add(travel, forKey: "travel")
            dot.add(fade, forKey: "fade")
        }
    }
}

/// One numbered step of the guide as a card: the number on a tinted badge, the step's name, what it asks for,
/// the command to copy when there is one, and the buttons that move the step along.
final class ServerSetupStepCard: UIView {

    static let inset: CGFloat = 18
    static let badgeSize: CGFloat = 30

    private let command: String?
    private let impact = UIImpactFeedbackGenerator(style: .light)
    private let notification = UINotificationFeedbackGenerator()

    init(number: Int, title: String, detail: String, command: String?, actions: [UIView] = []) {
        self.command = command
        super.init(frame: .zero)
        backgroundColor = .flaccySecondaryGroupedBackground
        layer.themedCornerRadius = 18
        layer.cornerCurve = .continuous

        let titleLabel = WelcomeViewController.label(title, style: .headline)
        titleLabel.accessibilityLabel = String(localized: "Step \(number): \(title)")
        titleLabel.accessibilityTraits = .header
        let detailLabel = WelcomeViewController.label(detail, style: .subheadline, color: .flaccySecondaryLabel)

        let text = UIStackView(arrangedSubviews: [titleLabel, detailLabel])
        text.axis = .vertical
        text.alignment = .fill
        text.spacing = 6
        if let command {
            text.addArrangedSubview(makeCommandRow(command))
            text.setCustomSpacing(12, after: detailLabel)
        }
        for action in actions { text.addArrangedSubview(action) }
        if !actions.isEmpty {
            text.setCustomSpacing(14, after: text.arrangedSubviews[text.arrangedSubviews.count - actions.count - 1])
        }

        let row = UIStackView(arrangedSubviews: [Self.makeBadge(number), text])
        row.alignment = .top
        row.spacing = 14
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: Self.inset),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.inset),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.inset),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func makeBadge(_ number: Int) -> UIView {
        let badge = UIView()
        badge.backgroundColor = .tintColor
        badge.layer.themedCornerRadius = badgeSize / 2
        badge.layer.masksToBounds = true
        badge.isAccessibilityElement = false
        badge.translatesAutoresizingMaskIntoConstraints = false
        let label = UILabel()
        label.text = number.formatted()
        label.font = UIFontMetrics(forTextStyle: .headline)
            .scaledFont(for: .monospacedDigitSystemFont(ofSize: 15, weight: .bold))
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(label)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: badgeSize),
            badge.heightAnchor.constraint(equalToConstant: badgeSize),
            label.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
        ])
        return badge
    }

    /// The command in a box that copies it. It may be typed by hand on a computer beside the phone, so it breaks at its
    /// words and slashes, grows with the text size, and reads from the left in every language.
    private func makeCommandRow(_ command: String) -> UIView {
        let label = UILabel()
        label.text = command
        label.font = UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .monospacedSystemFont(ofSize: 13, weight: .regular))
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .flaccyLabel
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.textAlignment = .left

        let icon = UIImageView(image: UIImage(
            systemName: "doc.on.doc", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        ))
        icon.tintColor = .tintColor
        icon.contentMode = .center
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIControl()
        row.backgroundColor = .flaccyTertiaryGroupedBackground
        row.layer.themedCornerRadius = 12
        row.layer.cornerCurve = .continuous
        row.semanticContentAttribute = .forceLeftToRight
        label.translatesAutoresizingMaskIntoConstraints = false
        icon.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(label)
        row.addSubview(icon)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: row.topAnchor, constant: 11),
            label.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -11),
            label.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 12),
            icon.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 10),
            icon.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -12),
            icon.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 34),
        ])
        row.addAction(UIAction { [weak self] _ in self?.copyCommand() }, for: .touchUpInside)
        row.isAccessibilityElement = true
        row.accessibilityLabel = command
        row.accessibilityHint = String(localized: "Copies the command")
        row.accessibilityTraits = .button
        row.accessibilityIdentifier = "welcome.guide.command"
        return row
    }

    private func copyCommand() {
        guard let command else { return }
        impact.impactOccurred()
        UIPasteboard.general.string = command
        notification.notificationOccurred(.success)
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Copied"))
    }
}

/// The top of the Flaccy Server guide, the part that sells it: the server mark on Flaccy Server's own gradient with what it
/// is for in one sentence, then the four things it does for every device the person owns.
final class ServerPitchView: UIStackView {

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 16
        addArrangedSubview(makeHero())
        addArrangedSubview(makeBenefits())
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    private func makeHero() -> UIView {
        let glyph = UIImageView(image: FlaccyServerHeroView.serverGlyph(side: 68))
        glyph.isAccessibilityElement = false
        glyph.layer.shadowColor = UIColor.black.cgColor
        glyph.layer.shadowOpacity = 0.25
        glyph.layer.shadowRadius = 12
        glyph.layer.shadowOffset = CGSize(width: 0, height: 6)

        let title = UILabel()
        title.text = WelcomeCopy.pitchTitle
        title.font = .scaled(.largeTitle, size: 28, weight: .heavy)
        title.textColor = .white
        title.textAlignment = .center
        title.numberOfLines = 0
        title.adjustsFontForContentSizeCategory = true
        title.accessibilityTraits = .header

        let lead = UILabel()
        lead.text = WelcomeCopy.pitchLead
        lead.font = .scaled(.body, size: 17, weight: .medium)
        lead.textColor = UIColor.white.withAlphaComponent(0.84)
        lead.textAlignment = .center
        lead.numberOfLines = 0
        lead.adjustsFontForContentSizeCategory = true

        let stack = UIStackView(arrangedSubviews: [glyph, title, lead])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.setCustomSpacing(18, after: glyph)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let backdrop = ServerPitchBackdropView()
        backdrop.translatesAutoresizingMaskIntoConstraints = false

        let card = UIView()
        card.clipsToBounds = true
        card.layer.themedCornerRadius = 28
        card.layer.cornerCurve = .continuous
        card.overrideUserInterfaceStyle = .dark
        card.addSubview(backdrop)
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: card.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 30),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -28),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -22),
        ])
        return card
    }

    private func makeBenefits() -> UIView {
        let benefits: [(symbol: String, title: String, detail: String)] = [
            ("music.note.house.fill", WelcomeCopy.pitchSpaceTitle, WelcomeCopy.pitchSpaceDetail),
            ("sparkles", WelcomeCopy.pitchLookupsTitle, WelcomeCopy.pitchLookupsDetail),
            ("arrow.triangle.2.circlepath", WelcomeCopy.pitchSyncTitle, WelcomeCopy.pitchSyncDetail),
            ("lock.shield.fill", WelcomeCopy.pitchFreeTitle, WelcomeCopy.pitchFreeDetail),
        ]
        let list = UIStackView(arrangedSubviews: benefits.map { Self.benefitRow(symbol: $0.symbol, title: $0.title, detail: $0.detail) })
        list.axis = .vertical
        list.spacing = 18
        list.translatesAutoresizingMaskIntoConstraints = false

        let card = UIView()
        card.backgroundColor = .flaccySecondaryGroupedBackground
        card.layer.themedCornerRadius = 22
        card.layer.cornerCurve = .continuous
        card.addSubview(list)
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: card.topAnchor, constant: 20),
            list.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -20),
            list.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            list.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
        ])
        return card
    }

    private static func benefitRow(symbol: String, title: String, detail: String) -> UIView {
        let tile = UIView()
        tile.backgroundColor = UIColor.tintColor.withAlphaComponent(0.14)
        tile.layer.themedCornerRadius = 11
        tile.layer.cornerCurve = .continuous
        tile.translatesAutoresizingMaskIntoConstraints = false
        let icon = UIImageView(image: UIImage(
            systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        ))
        icon.tintColor = .tintColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(icon)
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: 38),
            tile.heightAnchor.constraint(equalToConstant: 38),
            icon.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
        ])

        let titleLabel = WelcomeViewController.label(title, style: .headline)
        let detailLabel = WelcomeViewController.label(detail, style: .subheadline, color: .flaccySecondaryLabel)
        let text = UIStackView(arrangedSubviews: [titleLabel, detailLabel])
        text.axis = .vertical
        text.spacing = 2

        let row = IconTextRow(icon: tile, text: text, spacing: 14, alignment: .top)
        row.isAccessibilityElement = true
        row.accessibilityLabel = "\(title). \(detail)"
        return row
    }
}

/// The pitch's gradient: Flaccy's lossless teal into the indigo of the server mark, deep enough for white type in light and
/// dark appearance, with a soft light behind the mark.
private final class ServerPitchBackdropView: UIView {

    override class var layerClass: AnyClass { CAGradientLayer.self }

    private let glow = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        let gradient = layer as? CAGradientLayer
        gradient?.colors = [
            UIColor(red: 0.05, green: 0.32, blue: 0.42, alpha: 1).cgColor,
            UIColor(red: 0.17, green: 0.16, blue: 0.52, alpha: 1).cgColor,
            UIColor(red: 0.09, green: 0.06, blue: 0.24, alpha: 1).cgColor,
        ]
        gradient?.locations = [0, 0.55, 1]
        gradient?.startPoint = CGPoint(x: 0, y: 0)
        gradient?.endPoint = CGPoint(x: 1, y: 1)
        glow.type = .radial
        glow.colors = [UIColor.white.withAlphaComponent(0.22).cgColor, UIColor.white.withAlphaComponent(0).cgColor]
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        layer.addSublayer(glow)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let side = min(bounds.width, 360)
        glow.frame = CGRect(x: bounds.midX - side / 2, y: -side * 0.28, width: side, height: side)
        CATransaction.commit()
    }
}
