#if canImport(UIKit)
import UIKit

/// An icon beside its words that puts the icon above them at the accessibility text sizes, so the words keep the
/// whole width instead of a narrow column beside the icon.
final class IconTextRow: UIStackView {

    private let sideAlignment: UIStackView.Alignment

    init(icon: UIView, text: UIView, spacing: CGFloat, alignment: UIStackView.Alignment) {
        sideAlignment = alignment
        super.init(frame: .zero)
        addArrangedSubview(icon)
        addArrangedSubview(text)
        self.spacing = spacing
        applySizeCategory()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.applySizeCategory()
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    private func applySizeCategory() {
        let stacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        axis = stacked ? .vertical : .horizontal
        alignment = stacked ? .leading : sideAlignment
    }
}
#endif
