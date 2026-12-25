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

/// A block the page makes before it is scrolled to and keeps from then on, with its height already worked out.
class DiscoverKeptBlock: UIView {

    private var known: (width: CGFloat, size: UIContentSizeCategory, height: CGFloat)?

    /// How tall the block is in `width`, measured once for as long as nothing it shows changes.
    final func height(in width: CGFloat) -> CGFloat {
        let size = traitCollection.preferredContentSizeCategory
        if let known, known.width == width, known.size == size { return known.height }
        let room = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
        let height = systemLayoutSizeFitting(room, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        known = (width, size, height)
        return height
    }

    final func measureAnew() {
        known = nil
    }

    /// Lays `content` over the block. One no wider than `most` stays at the leading edge.
    final func host(_ content: UIView, most: CGFloat? = nil) {
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        let trailing = most == nil ? content.trailingAnchor.constraint(equalTo: trailingAnchor) : content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor), content.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor), trailing,
        ])
        guard let most else { return }
        let widest = content.widthAnchor.constraint(equalToConstant: most)
        widest.priority = .defaultHigh
        widest.isActive = true
    }
}

/// The place on the page of a block that is kept.
final class DiscoverKeptCell: UICollectionViewCell {

    /// One for every kind of block, so each finds the cell it stood in again.
    enum ReuseID: String, CaseIterable {
        case chips = "DiscoverChips"
        case browse = "DiscoverBrowse"
        case sources = "DiscoverSources"
    }

    private weak var block: DiscoverKeptBlock?
    private var sides = (left: CGFloat(0), right: CGFloat(0))

    func hold(_ block: DiscoverKeptBlock, _ metrics: DiscoverMetrics) {
        let isReversed = effectiveUserInterfaceLayoutDirection == .rightToLeft
        sides = isReversed ? (metrics.trailing, metrics.leading) : (metrics.leading, metrics.trailing)
        if block.superview !== contentView {
            contentView.subviews.forEach { $0.removeFromSuperview() }
            contentView.addSubview(block)
            self.block = block
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let block, block.superview === contentView else { return }
        let room = contentView.bounds
        let frame = CGRect(x: sides.left, y: 0, width: max(room.width - sides.left - sides.right, 0), height: room.height)
        if block.frame != frame { block.frame = frame }
    }

    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        guard let block else { return layoutAttributes }
        layoutAttributes.size.height = block.height(in: max(layoutAttributes.size.width - sides.left - sides.right, 0))
        return layoutAttributes
    }
}

/// The chips that narrow the page to one family of music.
final class DiscoverChipsRow: DiscoverKeptBlock {

    static let height: CGFloat = 36

    private let stack = UIStackView()
    private lazy var row = SidewaysRow(stack)
    private var chips: [(family: Discover.Family?, button: UIButton)] = []
    var onChoose: ((Discover.Family?) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.spacing = 8
        row.clipsToBounds = false
        host(row)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ families: [Discover.Family], chosen: Discover.Family?) {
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
        configuration.sitFlush(vertical: 10)
        configuration.contentInsets.leading = 8
        configuration.title = String(localized: "Try Again")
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

    /// How wide the card must be for the covers to stand beside the words and leave them lines worth reading.
    private static let leastBeside: CGFloat = 520
    /// And how wide for all of them to stand there.
    private static let leastSpread: CGFloat = 860
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let button = UIButton(configuration: .filled())
    private let fan = DiscoverCoverFan()
    private let words = UIStackView()
    private let row = UIStackView()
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
        for part in [titleLabel, detailLabel, button] { words.addArrangedSubview(part) }
        words.axis = .vertical
        words.alignment = .leading
        words.spacing = 6
        words.setCustomSpacing(16, after: detailLabel)
        for part in [words, fan] { row.addArrangedSubview(part) }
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

    /// Stands the covers over the words where the card is too narrow for both, and beside them where it is not.
    private func arrange(_ metrics: DiscoverMetrics, _ albums: [Discover.Album]) {
        let isStacked = metrics.usable < Self.leastBeside || traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        row.axis = isStacked ? .vertical : .horizontal
        row.alignment = isStacked ? .fill : .center
        row.insertArrangedSubview(fan, at: isStacked ? 0 : 1)
        fan.show(albums, isSpread: isStacked || metrics.usable >= Self.leastSpread)
    }

    func show(_ prompt: DiscoverPageModel.Prompt, _ metrics: DiscoverMetrics) {
        keep(metrics)
        titleLabel.text = prompt.title
        detailLabel.text = prompt.detail
        button.configuration?.title = prompt.button
        button.configuration?.image = UIImage(systemName: prompt.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        arrange(metrics, prompt.covers)
    }
}

/// The way to every album there is.
final class DiscoverBrowseBlock: DiscoverKeptBlock {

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

    func show(_ albums: Int) {
        let title = String(localized: "Browse All \(albums) Albums")
        guard button.configuration?.title != title else { return }
        button.configuration?.title = title
        measureAnew()
    }
}

/// Where everything on the page comes from and under which licence, with the way there.
final class DiscoverSourcesBlock: DiscoverKeptBlock {

    private let text = UITextView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        text.isEditable = false
        text.isScrollEnabled = false
        text.backgroundColor = .clear
        text.textContainerInset = .zero
        text.textContainer.lineFragmentPadding = 0
        text.adjustsFontForContentSizeCategory = true
        text.attributedText = DiscoverSources.page.attributed(font: .scaled(.footnote, size: 12, weight: .regular, maxSize: 20), colour: .flaccySecondaryLabel)
        text.linkTextAttributes = [.foregroundColor: UIColor.tintColor]
        host(text, most: 720)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
