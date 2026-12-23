import FlaccyCore
import UIKit

/// Two selectable plan cards — lifetime first and preselected, yearly second —
/// with a radio affordance, the store's localized price, and a caption that
/// says what each one buys. Lifetime leads because it is the product; yearly
/// stays listed for the person who wants the lower commitment.
final class PlanPickerView: UIView {

    private(set) var selectedPlan: PurchasePlan = .lifetime
    var onSelectionChange: ((PurchasePlan) -> Void)?

    private var offers: [PurchaseOffer] = []
    private let stack = UIStackView()
    private var cards: [PurchasePlan: PlanCardControl] = [:]

    var selectedOffer: PurchaseOffer? {
        offers.first { $0.plan == selectedPlan }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        for plan in [PurchasePlan.lifetime, .yearly] {
            let card = PlanCardControl(plan: plan)
            card.addAction(UIAction { [weak self] _ in self?.select(plan) }, for: .touchUpInside)
            cards[plan] = card
            stack.addArrangedSubview(card)
        }
        configure(offers: [], welcomeBackEnds: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(offers: [PurchaseOffer], welcomeBackEnds: Date?) {
        self.offers = offers
        let lifetime = offers.first { $0.plan == .lifetime }
        let yearly = offers.first { $0.plan == .yearly }
        cards[.lifetime]?.configure(
            offer: lifetime,
            caption: PaywallCopy.lifetimeCaption(lifetime: lifetime, yearly: yearly, welcomeBackEnds: welcomeBackEnds)
        )
        cards[.yearly]?.configure(offer: yearly, caption: PaywallCopy.yearlyCaption)
        for (plan, card) in cards {
            card.isSelectedPlan = plan == selectedPlan
        }
    }

    /// Selects a plan as if it had been tapped, for the paywall's own suggestion after a cancel.
    func choose(_ plan: PurchasePlan) {
        guard offers.contains(where: { $0.plan == plan }) else { return }
        select(plan)
    }

    private func select(_ plan: PurchasePlan) {
        guard plan != selectedPlan else { return }
        selectedPlan = plan
        for (candidate, card) in cards {
            card.isSelectedPlan = candidate == plan
        }
        onSelectionChange?(plan)
    }
}

private final class PlanCardControl: UIControl {

    private static let accent = QualityBadgeView.losslessTint

    let plan: PurchasePlan
    private let radio = UIImageView()
    private let titleLabel = UILabel()
    private let captionLabel = UILabel()
    private let priceLabel = UILabel()
    private let badge = PlanBadgeView(tint: PlanCardControl.accent)

    var isSelectedPlan = false {
        didSet { applySelection() }
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.15) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.985, y: 0.985) : .identity
            }
        }
    }

    init(plan: PurchasePlan) {
        self.plan = plan
        super.init(frame: .zero)
        layer.cornerRadius = 18
        layer.cornerCurve = .continuous
        layer.borderWidth = 1.5
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityIdentifier = "paywall.plan.\(plan.rawValue)"

        radio.contentMode = .center
        radio.setContentHuggingPriority(.required, for: .horizontal)
        radio.translatesAutoresizingMaskIntoConstraints = false
        radio.widthAnchor.constraint(equalToConstant: 24).isActive = true

        titleLabel.font = .scaled(.headline, size: 16, weight: .semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 0
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        captionLabel.font = .scaled(.footnote, size: 13, weight: .regular)
        captionLabel.adjustsFontForContentSizeCategory = true
        captionLabel.textColor = UIColor.white.withAlphaComponent(0.6)
        captionLabel.numberOfLines = 0

        let titleRow = UIStackView(arrangedSubviews: [titleLabel, badge, UIView()])
        titleRow.axis = .horizontal
        titleRow.spacing = 8
        titleRow.alignment = .center

        let textStack = UIStackView(arrangedSubviews: [titleRow, captionLabel])
        textStack.axis = .vertical
        textStack.spacing = 2

        priceLabel.font = .scaled(.headline, size: 16, weight: .bold)
        priceLabel.adjustsFontForContentSizeCategory = true
        priceLabel.textColor = .white
        priceLabel.textAlignment = .trailing
        priceLabel.setContentHuggingPriority(.required, for: .horizontal)
        priceLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [radio, textStack, priceLabel])
        row.axis = .horizontal
        row.spacing = 12
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
        ])

        switch plan {
        case .yearly:
            titleLabel.text = String(localized: "Yearly")
            badge.isHidden = true
        case .lifetime:
            titleLabel.text = String(localized: "Lifetime")
        }
        configure(offer: nil, caption: "")
        applySelection()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(offer: PurchaseOffer?, caption: String) {
        captionLabel.text = caption
        switch (plan, offer) {
        case (.yearly, let offer?):
            priceLabel.text = String(localized: "\(offer.displayPrice)/yr")
        case (.lifetime, let offer?):
            priceLabel.text = offer.displayPrice
        case (_, nil):
            priceLabel.text = "—"
        }
        if plan == .lifetime {
            titleLabel.text = PaywallCopy.lifetimeTitle(for: offer)
            let badgeText = PaywallCopy.lifetimeBadge(for: offer)
            badge.text = badgeText?.localizedUppercase
            badge.isHidden = badgeText == nil
        }
        refreshAccessibility()
    }

    private func applySelection() {
        let symbol = isSelectedPlan ? "checkmark.circle.fill" : "circle"
        radio.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        )
        radio.tintColor = isSelectedPlan ? Self.accent : UIColor.white.withAlphaComponent(0.35)
        backgroundColor = isSelectedPlan
            ? Self.accent.withAlphaComponent(0.14)
            : UIColor.white.withAlphaComponent(UIAccessibility.isReduceTransparencyEnabled ? 0.1 : 0.06)
        layer.borderColor = (isSelectedPlan ? Self.accent : UIColor.white.withAlphaComponent(0.1)).cgColor
        if isSelectedPlan {
            accessibilityTraits.insert(.selected)
        } else {
            accessibilityTraits.remove(.selected)
        }
        refreshAccessibility()
    }

    private func refreshAccessibility() {
        let badgeText = badge.isHidden ? nil : badge.text
        accessibilityLabel = [titleLabel.text, badgeText, priceLabel.text, captionLabel.text]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}

/// The small filled capsule beside a plan's name. Its words sit inside real padding and its ends are half its own
/// height, so it stays a capsule at every text size instead of a label squeezed between two spaces.
private final class PlanBadgeView: UIView {

    private let label = UILabel()

    var text: String? {
        didSet { label.attributedText = text.map(Self.spaced) }
    }

    init(tint: UIColor) {
        super.init(frame: .zero)
        backgroundColor = tint
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        label.adjustsFontForContentSizeCategory = true
        label.textAlignment = .center
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.setContentHuggingPriority(.required, for: .vertical)
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: Self.inset.height),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.inset.height),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset.width),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.inset.width),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.themedCornerRadius = bounds.height / 2
    }

    /// Capital letters this small read as a block without a little air between them.
    private static func spaced(_ words: String) -> NSAttributedString {
        NSAttributedString(string: words, attributes: [
            .font: UIFont.scaled(.caption2, size: 10, weight: .bold),
            .foregroundColor: UIColor.black,
            .kern: 0.5,
        ])
    }

    private static let inset = CGSize(width: 8, height: 3)
}
