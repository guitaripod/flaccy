import FlaccyCore
import MidgarUI
import UIKit

/// What can be done with an album, side by side: put it on the Wantlist or play it, get it, and hear half a minute of each
/// of its songs.
final class DiscoverActionRow: UIView {

    static let height: CGFloat = 44
    private static let spacing: CGFloat = 10

    private let main = DiscoverActionRow.button(isMain: true)
    private let get = DiscoverActionRow.button(isMain: false)
    private let preview = DiscoverPreviewButton()
    private lazy var row = UIStackView(arrangedSubviews: [main, get, preview])
    private var shown: (place: Discover.Place, canGet: Bool)?
    /// How wide the row is where there is room for both titles.
    private lazy var whole = widthAnchor.constraint(equalToConstant: 0)
    /// How wide the main button is where there is not.
    private lazy var share = main.widthAnchor.constraint(equalToConstant: 0)
    var onMain: (() -> Void)?
    var onGet: ((UIView) -> Void)?
    var onPreview: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        main.addAction(UIAction { [weak self] _ in self?.onMain?() }, for: .touchUpInside)
        get.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            onGet?(get)
        }, for: .touchUpInside)
        preview.addAction(UIAction { [weak self] _ in self?.onPreview?() }, for: .touchUpInside)
        get.configuration?.title = DiscoverCopy.getIt
        get.configuration?.image = UIImage(systemName: Self.getSymbol)
        row.spacing = Self.spacing
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let equal = main.widthAnchor.constraint(equalTo: get.widthAnchor)
        equal.priority = .defaultLow
        for width in [whole, share] { width.priority = .almostRequired }
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.heightAnchor.constraint(equalToConstant: Self.height),
            preview.widthAnchor.constraint(equalToConstant: Self.height),
            equal, whole,
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (row: DiscoverActionRow, _) in row.setNeedsLayout() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// A button knows how wide it wants to be only once it has drawn its symbol, so the widths are settled again after it has.
    override func layoutSubviews() {
        shareOut()
        super.layoutSubviews()
        row.layoutIfNeeded()
        shareOut()
    }

    /// How wide the row is with both titles at their full size.
    var wholeWidth: CGFloat { main.intrinsicContentSize.width + (get.isHidden ? 0 : get.intrinsicContentSize.width) + besideTitles }

    /// What the gaps and the round button take.
    private var besideTitles: CGFloat { (get.isHidden ? 0 : Self.spacing) + (preview.isHidden ? 0 : Self.height + Self.spacing) }

    /// Gives each button of a row too narrow for both titles what its words need at their smallest, and of what is left a part
    /// as large as what it still lacks. Left to the layout, one keeps its full size and the other's word breaks.
    private func shareOut() {
        let full = wholeWidth
        if whole.constant != full { whole.constant = full }
        let lacks = !get.isHidden && bounds.width > 0 && bounds.width < full
        if lacks {
            let room = bounds.width - besideTitles
            let (least, other) = (main.narrowestWidth, get.narrowestWidth)
            let (lack, otherLack) = (main.intrinsicContentSize.width - least, get.intrinsicContentSize.width - other)
            let left = room - least - other
            let width = left > 0 ? least + left * lack / max(lack + otherLack, 1) : room * least / (least + other)
            if share.constant != width.rounded(.down) { share.constant = width.rounded(.down) }
        }
        if share.isActive != lacks { share.isActive = lacks }
    }

    /// The buttons from the leading edge, for VoiceOver.
    var buttons: [UIView] { [main, get, preview].filter { !$0.isHidden } }

    /// The main button keeps its symbol, which alone tells whether the album is wanted.
    private static func button(isMain: Bool) -> WholeWordButton {
        var configuration = UIButton.Configuration.plain()
        configuration.baseForegroundColor = isMain ? .black : .white
        configuration.background.backgroundColor = isMain ? .white : .white.withAlphaComponent(0.2)
        configuration.cornerStyle = .capsule
        configuration.imagePadding = 6
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)
        let button = WholeWordButton(configuration: configuration)
        button.titleFont = { .scaled(.subheadline, size: 15, weight: .semibold, maxSize: 21) }
        button.titleLines = 1
        button.symbolYields = !isMain
        return button
    }

    static let getSymbol = "arrow.down.to.line"
    static let heldSymbol = DiscoverCopy.heldSymbol

    /// The main button's word, its symbol and what VoiceOver says for it, wherever the album stands with the person.
    static func title(at place: Discover.Place) -> String {
        switch place {
        case .owned: DiscoverCopy.play
        case .held: DiscoverCopy.owned
        case .part, .wanted, .none: DiscoverCopy.wantlistButton
        }
    }

    static func symbol(at place: Discover.Place) -> String {
        switch place {
        case .owned: "play.fill"
        case .held: heldSymbol
        case .wanted: "checkmark"
        case .part, .none: "plus"
        }
    }

    static func spoken(at place: Discover.Place) -> String { DiscoverCopy.corner(place) }

    /// `canGet` keeps Get It beside an album the library has, for a copy that lacks songs or is a lossy one.
    func show(_ place: Discover.Place, canPreview: Bool, isPreviewing: Bool, canGet: Bool = false) {
        let hasNoPreview = !canPreview || place == .owned
        if preview.isHidden != hasNoPreview {
            preview.isHidden = hasNoPreview
            setNeedsLayout()
        }
        preview.isPlaying = isPreviewing
        guard place != shown?.place || canGet != shown?.canGet else { return }
        shown = (place, canGet)
        main.configuration?.title = Self.title(at: place)
        main.configuration?.image = UIImage(systemName: Self.symbol(at: place))
        main.accessibilityLabel = Self.spoken(at: place)
        get.isHidden = place == .owned && !canGet
        setNeedsLayout()
    }
}

/// Plays half a minute and shows how much of it has been heard, by a ring that closes around its symbol.
final class DiscoverPreviewButton: UIButton {

    private let track = CAShapeLayer()
    private let ring = CAShapeLayer()
    private var link: CADisplayLink?

    var isPlaying = false {
        didSet {
            guard isPlaying != oldValue else { return }
            dress()
            follow()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        var configuration = UIButton.Configuration.plain()
        configuration.baseForegroundColor = .white
        configuration.background.backgroundColor = .white.withAlphaComponent(0.2)
        configuration.cornerStyle = .capsule
        configuration.contentInsets = .zero
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)
        self.configuration = configuration
        for shape in [track, ring] {
            shape.fillColor = nil
            shape.lineWidth = 2.5
            shape.lineCap = .round
            shape.isHidden = true
            layer.addSublayer(shape)
        }
        track.strokeColor = UIColor.white.withAlphaComponent(0.25).cgColor
        ring.strokeColor = UIColor.white.cgColor
        ring.strokeEnd = 0
        dress()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = min(bounds.width, bounds.height)
        let path = UIBezierPath(
            arcCenter: CGPoint(x: bounds.midX, y: bounds.midY), radius: side / 2 - 2.5, startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true
        ).cgPath
        for shape in [track, ring] {
            shape.frame = bounds
            shape.path = path
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        follow()
    }

    private func dress() {
        configuration?.image = UIImage(systemName: isPlaying ? "pause.fill" : "play.fill")
        accessibilityLabel = isPlaying ? String(localized: "Pause Preview") : String(localized: "Play Preview")
        for shape in [track, ring] { shape.isHidden = !isPlaying }
    }

    /// Follows the clip while it plays on screen, a few times a second.
    private func follow() {
        guard isPlaying, window != nil else {
            link?.invalidate()
            link = nil
            return
        }
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 15)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.strokeEnd = PreviewPlayer.shared.progress
        CATransaction.commit()
    }
}

/// The part of a card or a row a finger presses: it opens what it stands for, says while it is held, and has a menu.
final class DiscoverFace: UIControl {

    var onHold: ((Bool) -> Void)?
    /// What the menu lifts off the page.
    weak var lifted: UIView?
    var menu: (() -> UIMenu?)? {
        didSet { isContextMenuInteractionEnabled = menu != nil }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            if isHighlighted != oldValue { onHold?(isHighlighted) }
        }
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let menu else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu() }
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier identifier: any NSCopying
    ) -> UITargetedPreview? {
        lifted.map { UITargetedPreview(view: $0) }
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, dismissalPreviewForItemWithIdentifier identifier: any NSCopying
    ) -> UITargetedPreview? {
        lifted.flatMap { $0.window == nil ? nil : UITargetedPreview(view: $0) }
    }
}
