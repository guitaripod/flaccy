import UIKit

/// The app's buttons: a pill that turns white under the focus, and a round one for the player. Both are the system's own button,
/// so the remote, a keyboard, a game controller and VoiceOver all press them alike.
final class TVButton: UIButton {

    enum Style {
        case prominent
        case standard
        /// For what is there when it is looked for, such as the terms under a price.
        case small
        case round(CGFloat)
    }

    private let style: Style
    /// The round buttons are big, and the spinner of the system's button is not.
    private lazy var spinner: UIActivityIndicatorView = {
        let spinner = UIActivityIndicatorView(style: .large)
        add(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor), spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        return spinner
    }()
    /// Whether what the button switches is on, which tints it at rest and is read out.
    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            setNeedsUpdateConfiguration()
        }
    }

    var isBusy = false {
        didSet {
            guard isBusy != oldValue else { return }
            setNeedsUpdateConfiguration()
        }
    }

    /// Closer sides, for a label in a language of long words. Only the pills have sides to move.
    var isTight = false {
        didSet {
            guard isTight != oldValue, isPill else { return }
            configuration?.contentInsets.leading = isTight ? 24 : 40
            configuration?.contentInsets.trailing = isTight ? 24 : 40
            configuration?.imagePadding = isTight ? 10 : 16
        }
    }

    private var isPill: Bool {
        switch style {
        case .prominent, .standard: true
        case .small, .round: false
        }
    }

    private var isMenuOpen = false
    private var nextMenu: UIMenu?

    init(_ title: String?, symbol: String?, style: Style = .standard, action: (() -> Void)? = nil) {
        self.style = style
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.plain()
        configuration.cornerStyle = .capsule
        configuration.imagePadding = 16
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = if case .small = style { TVFont.card } else { TVFont.button }
            return outgoing
        }
        if case .round(let side) = style {
            configuration.contentInsets = .zero
            configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: side * 0.4, weight: .semibold)
            NSLayoutConstraint.activate([
                widthAnchor.constraint(equalToConstant: side),
                heightAnchor.constraint(equalToConstant: side),
            ])
        } else {
            let isSmall = if case .small = style { true } else { false }
            configuration.contentInsets = isSmall
                ? NSDirectionalEdgeInsets(top: 14, leading: 28, bottom: 14, trailing: 28)
                : NSDirectionalEdgeInsets(top: 20, leading: 40, bottom: 20, trailing: 40)
            configuration.titleLineBreakMode = .byTruncatingTail
            configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .callout, scale: .medium)
        }
        self.configuration = configuration
        configurationUpdateHandler = { button in (button as? TVButton)?.paint() }
        set(title, symbol: symbol)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowRadius = 18
        layer.shadowOffset = CGSize(width: 0, height: 10)
        if let action { addAction(UIAction { _ in action() }, for: .primaryActionTriggered) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func set(_ title: String?, symbol: String?) {
        configuration?.title = title
        configuration?.image = symbol.flatMap { UIImage(systemName: $0) }
    }

    /// How wide the button is when nothing presses it. A round one says so in a constraint, which a button's own sizes leave out.
    var wantedWidth: CGFloat {
        if case .round(let side) = style { side } else { intrinsicContentSize.width }
    }

    /// Moves the button's sides in when its label would otherwise be cut in `room`.
    func fit(_ room: CGFloat) {
        isTight = false
        isTight = wantedWidth > room
    }

    /// Gives the button its menu. One that takes the place of an open menu would lead the focus back to its first line, so it waits
    /// until that has closed.
    func offer(_ menu: UIMenu?) {
        if isMenuOpen { nextMenu = menu } else { self.menu = menu }
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        isMenuOpen = true
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        isMenuOpen = false
        guard let next = nextMenu else { return }
        nextMenu = nil
        menu = next
    }

    private func paint() {
        guard var next = configuration else { return }
        let focused = isFocused
        next.baseForegroundColor = focused ? TVColor.focusedInk : isOn ? TVColor.accent : TVColor.ink
        next.background.backgroundColor = ground(focused: focused)
        if case .round = style {
            showSpinner(focused: focused)
            if isBusy { next.baseForegroundColor = .clear }
        } else {
            next.showsActivityIndicator = isBusy
        }
        configuration = next
        alpha = isEnabled ? 1 : 0.4
        accessibilityTraits = isOn ? [.button, .selected] : .button
        layer.shadowOpacity = focused ? 0.45 : 0
        let scale: CGFloat = isHighlighted || !focused ? 1 : 1 + growth
        transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    /// How much the button grows under the focus: a long one by less, so that it stays off its neighbours.
    private var growth: CGFloat { min(0.08, 24 / max(bounds.width, 1)) }

    private func showSpinner(focused: Bool) {
        guard isBusy else {
            if spinner.isAnimating { spinner.stopAnimating() }
            return
        }
        spinner.color = focused ? TVColor.focusedInk : TVColor.ink
        bringSubviewToFront(spinner)
        spinner.startAnimating()
    }

    private func ground(focused: Bool) -> UIColor {
        if focused { return TVColor.focused }
        if case .prominent = style { return UIColor(white: 1, alpha: 0.24) }
        return TVColor.platter
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        coordinator.addCoordinatedAnimations {
            self.setNeedsUpdateConfiguration()
            self.updateConfiguration()
        }
    }
}
