import FlaccyCore
import MidgarOffersUI
import UIKit

/// The selectable plan cards — lifetime first and preselected, then yearly and
/// monthly — with a radio affordance, the store's localized price, and a caption
/// that says what each one buys. Lifetime leads because it is the product; yearly
/// and monthly stay listed for the person who wants the lower commitment, and
/// monthly has no card where it is not on offer. A plan that a campaign sells for less opens selected, until the person picks for themselves.
final class PlanPickerView: UIView {

    private(set) var selectedPlan: PurchasePlan = .lifetime
    var onSelectionChange: ((PurchasePlan) -> Void)?

    private var offers: [PurchaseOffer] = []
    private var hasChosen = false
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
        for plan in [PurchasePlan.lifetime, .yearly, .monthly] {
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
        if !hasChosen, let offered = offers.first(where: { $0.campaign != nil }) { selectedPlan = offered.plan }
        let lifetime = offers.first { $0.plan == .lifetime }
        let yearly = offers.first { $0.plan == .yearly }
        cards[.lifetime]?.configure(
            offer: lifetime,
            caption: PaywallCopy.lifetimeCaption(lifetime: lifetime, yearly: yearly, welcomeBackEnds: welcomeBackEnds)
        )
        cards[.yearly]?.configure(offer: yearly, caption: PaywallCopy.yearlyCaption(for: yearly))
        let monthly = offers.first { $0.plan == .monthly }
        cards[.monthly]?.configure(offer: monthly, caption: PaywallCopy.monthlyCaption)
        cards[.monthly]?.isHidden = monthly == nil && !offers.isEmpty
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
        hasChosen = true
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
    private let nameLabel = WholeWordLabel()
    private let badge = PlanBadgeView(tint: PlanCardControl.accent)
    private let nameRow = WrappingRow(spacing: 8, lineSpacing: 4)
    private let captionLabel = WholeWordLabel()
    private let priceLabel = UILabel()
    private let regularPriceLabel = UILabel()
    private let prices = UIStackView()
    private var spokenRegularPrice: String?
    private let words = UIStackView()
    private let row = UIStackView()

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

        nameLabel.font = .scaled(.headline, size: 16, weight: .semibold)
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.textColor = .white
        nameLabel.numberOfLines = 0

        captionLabel.font = .scaled(.footnote, size: 13, weight: .regular)
        captionLabel.adjustsFontForContentSizeCategory = true
        captionLabel.textColor = UIColor.white.withAlphaComponent(0.6)
        captionLabel.numberOfLines = 0

        for view in [nameRow, captionLabel] { words.addArrangedSubview(view) }
        words.axis = .vertical
        words.spacing = 2

        priceLabel.font = .scaled(.headline, size: 16, weight: .bold)
        priceLabel.adjustsFontForContentSizeCategory = true
        priceLabel.textColor = .white
        regularPriceLabel.font = .scaled(.footnote, size: 13, weight: .medium)
        regularPriceLabel.adjustsFontForContentSizeCategory = true
        regularPriceLabel.textColor = UIColor.white.withAlphaComponent(0.6)
        regularPriceLabel.isHidden = true
        for label in [regularPriceLabel, priceLabel] {
            label.setContentHuggingPriority(.required, for: .horizontal)
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
            prices.addArrangedSubview(label)
        }
        prices.axis = .vertical
        prices.alignment = .trailing
        prices.setContentHuggingPriority(.required, for: .horizontal)

        for view in [radio, words] { row.addArrangedSubview(view) }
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
        placePrice()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.placePrice()
        }

        configure(offer: nil, caption: "")
        applySelection()
    }

    /// The price stands at the far end of the card. At the accessibility text sizes it goes under the plan's name, since
    /// beside it the two would share a line that holds neither.
    private func placePrice() {
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
            prices.alignment = .leading
            words.takeIn(prices, at: 1)
        } else {
            prices.alignment = .trailing
            row.takeIn(prices)
        }
        nameRow.setNeedsLayout()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(offer: PurchaseOffer?, caption: String) {
        captionLabel.text = caption
        switch plan {
        case .monthly:
            nameLabel.text = PaywallCopy.monthlyTitle
            badge.text = nil
            priceLabel.text = offer.map(PaywallCopy.monthlyPrice) ?? "—"
        case .yearly:
            nameLabel.text = String(localized: "Yearly")
            badge.text = PaywallCopy.yearlyBadge(for: offer)?.localizedUppercase
            priceLabel.text = offer.map { String(localized: "\($0.displayPrice)/yr") } ?? "—"
        case .lifetime:
            nameLabel.text = PaywallCopy.lifetimeTitle(for: offer)
            badge.text = PaywallCopy.lifetimeBadge(for: offer)?.localizedUppercase
            priceLabel.text = offer?.displayPrice ?? "—"
        }
        regularPriceLabel.attributedText = PaywallCopy.struckPrice(for: offer).map {
            NSAttributedString(string: $0, attributes: [.strikethroughStyle: NSUnderlineStyle.single.rawValue])
        }
        regularPriceLabel.isHidden = regularPriceLabel.attributedText == nil
        spokenRegularPrice = offer?.campaign?.spokenRegularPrice
        nameRow.show(badge.text == nil ? [nameLabel] : [nameLabel, badge])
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
        accessibilityLabel = [nameLabel.text, badge.text, priceLabel.text, spokenRegularPrice, captionLabel.text]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}
