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
        wifi.setContentHuggingPriority(.required, for: .horizontal)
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
            travel.fromValue = mirrors ? trailing : leading
            travel.toValue = mirrors ? leading : trailing
            travel.duration = 2.2
            travel.repeatCount = .infinity
            travel.beginTime = CACurrentMediaTime() + Double(index) * 1.1
            travel.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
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

    private func makeCommandRow(_ command: String) -> UIView {
        let label = UILabel()
        label.text = command
        label.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .flaccyLabel
        label.numberOfLines = 0
        label.lineBreakMode = .byCharWrapping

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
