import FlaccyCore
import MidgarUI
import UIKit

/// A block of Discover's page that keeps its content between the page's margins.
class DiscoverBlockCell: UICollectionViewCell {

    private(set) var sides: (leading: NSLayoutConstraint, trailing: NSLayoutConstraint)!

    /// Lays `content` between the margins. One no wider than `most` stays at the leading edge.
    func host(_ content: UIView, most: CGFloat? = nil) {
        content.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(content)
        let trailing = most == nil
            ? content.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
            : content.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor)
        sides = (content.leadingAnchor.constraint(equalTo: contentView.leadingAnchor), trailing)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: contentView.topAnchor), content.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            sides.leading, sides.trailing,
        ])
        guard let most else { return }
        let widest = content.widthAnchor.constraint(equalToConstant: most)
        widest.priority = .defaultHigh
        widest.isActive = true
    }

    func keep(_ metrics: DiscoverMetrics) {
        sides.leading.constant = metrics.leading
        sides.trailing.constant = -metrics.trailing
    }
}

/// The chips that narrow the page to one family of music.
final class DiscoverChipsCell: UICollectionViewCell {

    static let reuseID = "DiscoverChipsCell"
    static let height: CGFloat = 36

    private let stack = UIStackView()
    private lazy var row = SidewaysRow(stack)
    private var chips: [(family: Discover.Family?, button: UIButton)] = []
    private var sides: (leading: NSLayoutConstraint, trailing: NSLayoutConstraint)!
    var onChoose: ((Discover.Family?) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.spacing = 8
        row.clipsToBounds = false
        contentView.addSubview(row)
        sides = (row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor), row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor))
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentView.topAnchor), row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            sides.leading, sides.trailing,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ families: [Discover.Family], chosen: Discover.Family?, _ metrics: DiscoverMetrics) {
        sides.leading.constant = metrics.leading
        sides.trailing.constant = -metrics.trailing
        let wanted: [Discover.Family?] = [nil] + families.map(Optional.some)
        if wanted != chips.map(\.family) {
            chips.forEach { $0.button.removeFromSuperview() }
            chips = wanted.map { ($0, chip($0)) }
            chips.forEach { stack.addArrangedSubview($0.button) }
        }
        for chip in chips {
            chip.button.isSelected = chip.family == chosen
        }
    }

    private func chip(_ family: Discover.Family?) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.title = family.map(DiscoverCopy.family) ?? DiscoverCopy.all
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 15, bottom: 0, trailing: 15)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.scaled(.subheadline, size: 15, weight: .semibold, maxSize: 20)
            return attributes
        }
        let button = UIButton(configuration: configuration)
        button.configurationUpdateHandler = { button in
            button.configuration?.background.backgroundColor = button.isSelected ? .flaccyLabel : .flaccyTertiaryFill
            button.configuration?.baseForegroundColor = button.isSelected ? .flaccyBackground : .flaccyLabel
        }
        button.addAction(UIAction { [weak self] _ in self?.press(family) }, for: .touchUpInside)
        button.highlightsUnderPointer(cornerRadius: Self.height / 2)
        return button
    }

    /// Chooses a chip; the one that is on goes back to everything.
    private func press(_ family: Discover.Family?) {
        let isOn = chips.first { $0.family == family }?.button.isSelected == true
        guard !(isOn && family == nil) else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        onChoose?(isOn ? nil : family)
    }
}

/// Why the page is an old one, with a way to ask again.
final class DiscoverNoticeCell: DiscoverBlockCell {

    static let reuseID = "DiscoverNoticeCell"
    private let label = UILabel()
    var onRetry: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        let icon = UIImageView(image: UIImage(systemName: "wifi.exclamationmark"))
        icon.tintColor = .flaccySecondaryLabel
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.font = .scaled(.footnote, size: 14, weight: .regular)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .flaccySecondaryLabel
        label.numberOfLines = 0
        var configuration = UIButton.Configuration.plain()
        configuration.title = String(localized: "Try Again")
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 0)
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.onRetry?()
        })
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [icon, label, button])
        row.alignment = .center
        row.spacing = 10
        host(row)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ notice: String, _ metrics: DiscoverMetrics) {
        keep(metrics)
        label.text = notice
    }
}

/// A card that says one thing about the page and offers one step: the plan once the free days are over, or music while
/// there is too little to go by.
final class DiscoverPromptCell: DiscoverBlockCell {

    static let reuseID = "DiscoverPromptCell"

    private static let side: CGFloat = 84
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let button = UIButton(configuration: .filled())
    private let fan = UIView()
    private let covers = (0..<3).map { _ in DiscoverCoverView(radius: 8) }
    var onPress: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        let card = UIView()
        card.backgroundColor = .flaccyQuaternaryFill
        card.layer.cornerRadius = 24
        card.layer.cornerCurve = .continuous
        titleLabel.font = .scaled(.title3, size: 20, weight: .bold, maxSize: 30)
        titleLabel.accessibilityTraits = .header
        detailLabel.font = .scaled(.subheadline, size: 15, weight: .regular, maxSize: 23)
        detailLabel.textColor = .flaccySecondaryLabel
        for label in [titleLabel, detailLabel] {
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
        }
        button.configuration?.cornerStyle = .capsule
        button.configuration?.baseBackgroundColor = .flaccyLabel
        button.configuration?.baseForegroundColor = .flaccyBackground
        button.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20)
        button.configuration?.imagePadding = 8
        button.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.scaled(.subheadline, size: 16, weight: .semibold, maxSize: 22)
            return attributes
        }
        button.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.onPress?()
        }, for: .touchUpInside)
        fanOut()
        let words = UIStackView(arrangedSubviews: [titleLabel, detailLabel, button])
        words.axis = .vertical
        words.alignment = .leading
        words.spacing = 6
        words.setCustomSpacing(16, after: detailLabel)
        let row = UIStackView(arrangedSubviews: [words, fan])
        row.alignment = .center
        row.spacing = 16
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 20), row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -20),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20), row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
        ])
        host(card)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Three covers, each a little behind and beside the next.
    private func fanOut() {
        fan.alpha = 0.55
        fan.isUserInteractionEnabled = false
        for (place, cover) in covers.enumerated().reversed() {
            cover.translatesAutoresizingMaskIntoConstraints = false
            fan.addSubview(cover)
            cover.transform = CGAffineTransform(rotationAngle: CGFloat(place - 1) * 0.12)
            NSLayoutConstraint.activate([
                cover.widthAnchor.constraint(equalToConstant: Self.side), cover.heightAnchor.constraint(equalToConstant: Self.side),
                cover.centerYAnchor.constraint(equalTo: fan.centerYAnchor, constant: place == 1 ? 0 : 5),
                cover.centerXAnchor.constraint(equalTo: fan.centerXAnchor, constant: CGFloat(place - 1) * 24),
            ])
        }
        NSLayoutConstraint.activate([
            fan.widthAnchor.constraint(equalToConstant: Self.side + 60), fan.heightAnchor.constraint(equalToConstant: Self.side + 20),
        ])
    }

    func show(_ prompt: DiscoverPageModel.Prompt, _ metrics: DiscoverMetrics) {
        keep(metrics)
        titleLabel.text = prompt.title
        detailLabel.text = prompt.detail
        button.configuration?.title = prompt.button
        button.configuration?.image = UIImage(systemName: prompt.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        fan.isHidden = prompt.covers.count < covers.count || metrics.usable < 340
        for (cover, album) in zip(covers, prompt.covers) { cover.show(album, side: Self.side) }
    }
}

/// The way to every album there is.
final class DiscoverBrowseCell: DiscoverBlockCell {

    static let reuseID = "DiscoverBrowseCell"
    private let button = UIButton(configuration: .plain())
    var onPress: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        button.configuration?.image = UIImage(systemName: "square.grid.2x2")
        button.configuration?.imagePadding = 8
        button.configuration?.baseForegroundColor = .flaccyLabel
        button.configuration?.cornerStyle = .capsule
        button.configuration?.background.backgroundColor = .flaccyTertiaryFill
        button.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 20, bottom: 14, trailing: 20)
        button.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.scaled(.body, size: 16, weight: .semibold, maxSize: 23)
            return attributes
        }
        button.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.onPress?()
        }, for: .touchUpInside)
        host(button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ albums: Int, _ metrics: DiscoverMetrics) {
        keep(metrics)
        button.configuration?.title = String(localized: "Browse All \(albums) Albums")
    }
}

/// Where everything on the page comes from and under which licence, with the way there.
final class DiscoverSourcesCell: DiscoverBlockCell, UITextViewDelegate {

    static let reuseID = "DiscoverSourcesCell"
    private let text = UITextView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        text.isEditable = false
        text.isScrollEnabled = false
        text.backgroundColor = .clear
        text.textContainerInset = .zero
        text.textContainer.lineFragmentPadding = 0
        text.adjustsFontForContentSizeCategory = true
        host(text, most: 720)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ metrics: DiscoverMetrics) {
        keep(metrics)
        text.attributedText = DiscoverSources.page.attributed(font: .scaled(.footnote, size: 12, weight: .regular, maxSize: 20), colour: .flaccySecondaryLabel)
        text.linkTextAttributes = [.foregroundColor: UIColor.tintColor]
    }
}
