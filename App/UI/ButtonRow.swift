import UIKit

/// Buttons side by side, each as wide as the next unless told otherwise. At the accessibility text sizes they stand one
/// under the other, since a third of a small phone's width holds hardly a word there.
final class ButtonRow: UIStackView {

    init(_ buttons: [UIView], spacing: CGFloat, distribution: UIStackView.Distribution = .fillEqually) {
        super.init(frame: .zero)
        buttons.forEach(addArrangedSubview)
        self.spacing = spacing
        self.distribution = distribution
        applySizeCategory()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.applySizeCategory()
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func applySizeCategory() {
        axis = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
    }
}
