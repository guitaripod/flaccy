import FlaccyCore
import MidgarOffersUI
import UIKit

/// One plan on the paywall. Pressing it buys it, so the card says all there is to know: what it is called, what it costs, and
/// what the money does.
final class TVPlanCard: UIButton {

    private let nameLabel = UILabel.tv(font: TVFont.section)
    private let badge = UILabel.tv(font: TVFont.small, alignment: .center)
    private let badgeGround = UIView()
    private let price = UILabel.tv(font: TVFont.title)
    private let regularPrice = UILabel.tv(font: TVFont.caption, color: TVColor.secondInk)
    private let caption = UILabel.tv(font: TVFont.caption, color: TVColor.secondInk, lines: 0)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let ground = UIView()
    private let sides: CGFloat = 36
    private let gap: CGFloat = 18
    private var leads = false

    init(action: @escaping () -> Void) {
        super.init(frame: .zero)
        configuration = nil
        ground.layer.cornerRadius = 28
        ground.layer.cornerCurve = .continuous
        ground.layer.shadowColor = UIColor.black.cgColor
        ground.layer.shadowRadius = 26
        ground.layer.shadowOffset = CGSize(width: 0, height: 14)
        badgeGround.layer.cornerRadius = 10
        badgeGround.addSubview(badge)
        badge.pin(to: badgeGround, insets: .init(top: 4, leading: 14, bottom: 4, trailing: 14))
        badgeGround.setContentHuggingPriority(.required, for: .horizontal)
        badgeGround.setContentCompressionResistancePriority(.required, for: .horizontal)
        for label in [regularPrice, price] {
            label.setContentHuggingPriority(.required, for: .horizontal)
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        regularPrice.isHidden = true
        let spacer = UIView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let top = UIStackView.tv(.horizontal, spacing: gap, alignment: .center, [nameLabel, badgeGround, spacer, spinner, regularPrice, price])
        let column = UIStackView.tv(.vertical, spacing: 4, [top, caption])
        addSubview(ground)
        addSubview(column)
        ground.pin(to: self)
        column.pin(to: self, insets: .init(top: 14, leading: sides, bottom: 16, trailing: sides))
        for view in [ground, column] { view.isUserInteractionEnabled = false }
        addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
        isAccessibilityElement = true
        accessibilityTraits = .button
        paint()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var isBusy = false {
        didSet {
            if isBusy { spinner.startAnimating() } else { spinner.stopAnimating() }
            setNeedsLayout()
        }
    }

    /// Whether the page has no height to spare, so the price is set no larger than the plan's name.
    var isCrowded = false {
        didSet {
            guard isCrowded != oldValue else { return }
            price.font = isCrowded ? nameLabel.font : TVFont.title
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fitBadge()
    }

    /// The name and the prices are always whole. The badge says once more what the caption or the prices say, so it stays away where
    /// they do not all fit on one line.
    private func fitBadge() {
        let spinnerRoom = isBusy ? spinner.intrinsicContentSize.width + gap : 0
        let badgeWidth = badge.intrinsicContentSize.width + 28
        let regularRoom = regularPrice.isHidden ? 0 : regularPrice.intrinsicContentSize.width + gap
        let line = nameLabel.intrinsicContentSize.width + badgeWidth + price.intrinsicContentSize.width + spinnerRoom + regularRoom + gap * 3
        let hides = badge.text == nil || line > bounds.width - sides * 2
        if badgeGround.isHidden != hides { badgeGround.isHidden = hides }
    }

    func show(name: String, badge text: String?, price amount: String, offer: PurchaseOffer, caption words: String, hint: String, leads: Bool) {
        self.leads = leads
        nameLabel.text = name
        badge.text = text
        price.text = amount
        regularPrice.attributedText = PaywallCopy.struckPrice(for: offer).map {
            NSAttributedString(string: $0, attributes: [.strikethroughStyle: NSUnderlineStyle.single.rawValue])
        }
        regularPrice.isHidden = regularPrice.attributedText == nil
        caption.text = words
        setNeedsLayout()
        accessibilityLabel = [name, amount, offer.campaign?.spokenRegularPrice, words].compactMap { $0 }.joined(separator: ". ")
        accessibilityHint = hint
        paint()
    }

    private func paint() {
        let focused = isFocused
        ground.backgroundColor = focused ? TVColor.focused : UIColor(white: 1, alpha: leads ? 0.16 : 0.09)
        ground.layer.shadowOpacity = focused ? 0.5 : 0
        nameLabel.textColor = focused ? TVColor.focusedInk : TVColor.ink
        price.textColor = nameLabel.textColor
        caption.textColor = focused ? TVColor.focusedSecondInk : TVColor.secondInk
        regularPrice.textColor = caption.textColor
        badgeGround.backgroundColor = focused ? TVColor.focusedInk : TVColor.accent
        badge.textColor = focused ? .white : TVColor.focusedInk
        spinner.color = nameLabel.textColor
        let scale: CGFloat = isHighlighted ? 1 : focused ? 1.035 : 1
        transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    override var isHighlighted: Bool {
        didSet { UIView.animate(withDuration: 0.12) { self.paint() } }
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        coordinator.addCoordinatedAnimations { self.paint() }
    }
}
