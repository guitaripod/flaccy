import UIKit

/// The second row of chips under the filter chips: this device and each server. At most one is
/// lit, and tapping the lit one turns it off so every source shows again. The Download button for
/// what the list shows stays at the end of the row, however far the chips scroll.
final class SourceChipsView: UIView {

    private static let fadeWidth: CGFloat = 28
    /// How far above and below the row its chips' glass may still draw while the row fades.
    private static let glassReach: CGFloat = 12

    var onSelect: ((LibrarySource?) -> Void)?

    private let stack = UIStackView()
    private let selection = UISelectionFeedbackGenerator()
    private var chips: [(choice: LibrarySourceChoice, capsule: GlassCapsule)] = []
    private var selected: LibrarySource?
    private let row: SidewaysRow
    private var rowEnd: NSLayoutConstraint!
    private let chipsArea = UIView()
    private let fade = CAGradientLayer()
    /// The room and the chips the lit one was last brought into view for, nil when that is to be done anew.
    private var revealedFor: (area: CGFloat, chips: CGFloat)?
    /// Somebody moved the row, which then stays where they left it until another chip is lit.
    private var isMovedByHand = false
    private var download: (button: DownloadButton, capsule: GlassCapsule)?

    override init(frame: CGRect) {
        row = SidewaysRow(stack, inset: 16)
        super.init(frame: frame)
        stack.axis = .horizontal
        stack.spacing = 8
        stack.alignment = .center
        row.alwaysBounceHorizontal = true
        row.clipsToBounds = false
        row.delegate = self
        row.onLayout = { [weak self] in self?.keepSelectedInView() }
        chipsArea.translatesAutoresizingMaskIntoConstraints = false
        addSubview(chipsArea)
        chipsArea.addSubview(row)
        rowEnd = chipsArea.trailingAnchor.constraint(equalTo: trailingAnchor)
        NSLayoutConstraint.activate([
            chipsArea.topAnchor.constraint(equalTo: topAnchor),
            chipsArea.leadingAnchor.constraint(equalTo: leadingAnchor),
            rowEnd,
            chipsArea.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.topAnchor.constraint(equalTo: chipsArea.topAnchor),
            row.leadingAnchor.constraint(equalTo: chipsArea.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: chipsArea.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: chipsArea.bottomAnchor),
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.configure(choices: self.chips.map(\.choice), selected: self.selected)
        }
    }

    /// Puts the Download button at the end of the row, where it shows only while it has something to say.
    func install(download button: DownloadButton) {
        let capsule = GlassCapsule(hosting: button, height: 34)
        capsule.isHidden = true
        capsule.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(capsule)
        NSLayoutConstraint.activate([
            capsule.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -16),
            capsule.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        download = (button, capsule)
        button.onChange = { [weak self] offer in self?.makeRoom(for: offer) }
    }

    /// The chips end shortly before the button, and fade out there when they are too many to stand beside it.
    private func makeRoom(for offer: RemoteDownloadOffer) {
        guard let download else { return }
        let shows = offer != .nothing
        guard shows == download.capsule.isHidden else { return }
        rowEnd.isActive = false
        rowEnd = shows
            ? chipsArea.trailingAnchor.constraint(equalTo: download.capsule.leadingAnchor, constant: -4)
            : chipsArea.trailingAnchor.constraint(equalTo: trailingAnchor)
        rowEnd.isActive = true
        chipsArea.layer.mask = shows ? fade : nil
        download.capsule.isHidden = !shows
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        chipsArea.layoutIfNeeded()
        fadeEnd()
    }

    /// The Download button comes and grows as songs are counted, and takes its room from the chips. Chips made anew get
    /// their places a layout pass after the row did.
    private func keepSelectedInView() {
        let room = (area: chipsArea.bounds.width, chips: row.contentSize.width)
        let hasPlaces = chips.allSatisfy { $0.capsule.bounds.width > 0 }
        guard !isMovedByHand, room.area > 0, hasPlaces, revealedFor.map({ $0 != room }) ?? true else { return }
        revealedFor = room
        revealSelected(animated: false)
    }

    /// Fades the chips out before the button, less and less as the last one comes into view.
    private func fadeEnd() {
        guard chipsArea.layer.mask != nil, chipsArea.bounds.width > 0 else { return }
        let hidden = min(row.hiddenAhead, Self.fadeWidth)
        let end = UIColor.black.withAlphaComponent(1 - hidden / Self.fadeWidth).cgColor
        let mirrored = effectiveUserInterfaceLayoutDirection == .rightToLeft
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = chipsArea.bounds.insetBy(dx: 0, dy: -Self.glassReach)
        fade.startPoint = CGPoint(x: mirrored ? 1 : 0, y: 0.5)
        fade.endPoint = CGPoint(x: mirrored ? 0 : 1, y: 0.5)
        fade.colors = [UIColor.black.cgColor, UIColor.black.cgColor, end]
        fade.locations = [0, NSNumber(value: Double(1 - Self.fadeWidth / chipsArea.bounds.width)), 1]
        CATransaction.commit()
    }

    /// Brings the lit chip out from behind the button's end of the row.
    private func revealSelected(animated: Bool) {
        guard let chip = chips.first(where: { $0.choice.source == selected })?.capsule else { return }
        let frame = row.convert(chip.bounds, from: chip).insetBy(dx: -Self.fadeWidth, dy: 0)
        row.scrollRectToVisible(frame, animated: animated)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(choices: [LibrarySourceChoice], selected: LibrarySource?) {
        self.selected = selected
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        chips = choices.map { choice in
            let capsule = makeChip(for: choice)
            stack.addArrangedSubview(capsule)
            return (choice, capsule)
        }
        applySelection(animated: false)
        revealedFor = nil
        isMovedByHand = false
        setNeedsLayout()
    }

    func setSelected(_ source: LibrarySource?, animated: Bool = true) {
        selected = source
        isMovedByHand = false
        applySelection(animated: animated)
        revealSelected(animated: animated)
    }

    private func makeChip(for choice: LibrarySourceChoice) -> GlassCapsule {
        var config = UIButton.Configuration.plain()
        config.title = choice.title
        config.image = UIImage(
            systemName: choice.icon,
            withConfiguration: UIImage.SymbolConfiguration.scaled(.subheadline, size: 11, weight: .semibold, maxSize: 17)
        )
        config.imagePadding = 5
        config.baseForegroundColor = .flaccyLabel
        config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = .scaled(.subheadline, size: 13, weight: .semibold, maxSize: 20)
            return outgoing
        }
        let button = UIButton(configuration: config)
        button.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.selection.selectionChanged()
            let next: LibrarySource? = self.selected == choice.source ? nil : choice.source
            self.setSelected(next)
            self.onSelect?(next)
        }, for: .touchUpInside)
        button.accessibilityLabel = String(localized: "\(choice.title) source")
        return GlassCapsule(hosting: button, height: 34)
    }

    private func applySelection(animated: Bool) {
        for chip in chips {
            let isOn = chip.choice.source == selected
            chip.capsule.setActive(isOn, animated: animated)
            chip.capsule.accessibilityTraits = isOn ? [.button, .selected] : .button
            if let button = firstButton(in: chip.capsule) {
                button.isSelected = isOn
                button.accessibilityTraits = isOn ? [.button, .selected] : .button
            }
        }
    }

    private func firstButton(in view: UIView) -> UIButton? {
        for sub in view.subviews {
            if let button = sub as? UIButton { return button }
            if let button = firstButton(in: sub) { return button }
        }
        return nil
    }
}

extension SourceChipsView: UIScrollViewDelegate {

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        isMovedByHand = true
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        fadeEnd()
    }
}
