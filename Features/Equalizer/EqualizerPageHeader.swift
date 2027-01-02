import UIKit

/// The top of a page pushed inside the equalizer's sheet: the way back, the page's name and what the page offers at the
/// end. The arrow and the end keep their room, and a long name takes a second line.
final class EqualizerPageHeader: UIStackView {

    var title: String? {
        get { titleLabel.text }
        set { titleLabel.text = newValue }
    }

    private let titleLabel = WholeWordLabel()

    init(title: String? = nil, accent: UIColor, backLabel: String, end: UIView? = nil, goBack: @escaping () -> Void) {
        super.init(frame: .zero)
        alignment = .center
        spacing = 4
        translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = title
        titleLabel.font = .equalizerRounded(.title1, size: 28, weight: .bold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0
        titleLabel.textColor = .white
        titleLabel.accessibilityTraits = .header
        titleLabel.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        [Self.arrow(accent, label: backLabel, goBack), titleLabel, end].compactMap { $0 }.forEach(addArrangedSubview)
    }

    /// Puts the header at the top of a page of the sheet, closer to its edge on a phone held sideways, where every line
    /// of height counts.
    func keepToTop(of page: UIView) {
        page.addSubview(self)
        let top = topAnchor.constraint(equalTo: page.topAnchor, constant: Self.top(in: traitCollection))
        NSLayoutConstraint.activate([
            top,
            leadingAnchor.constraint(equalTo: page.safeAreaLayoutGuide.leadingAnchor, constant: 14),
            trailingAnchor.constraint(equalTo: page.safeAreaLayoutGuide.trailingAnchor, constant: -20),
        ])
        registerForTraitChanges([UITraitVerticalSizeClass.self]) { (header: EqualizerPageHeader, _) in
            top.constant = Self.top(in: header.traitCollection)
        }
    }

    private static func top(in traits: UITraitCollection) -> CGFloat {
        traits.verticalSizeClass == .compact ? 16 : 30
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private static func arrow(_ accent: UIColor, label: String, _ goBack: @escaping () -> Void) -> UIButton {
        let arrow = UIButton(type: .system)
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(
            systemName: "chevron.backward", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        )
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 8)
        arrow.configuration = configuration
        arrow.tintColor = accent
        arrow.accessibilityLabel = label
        arrow.addAction(UIAction { _ in goBack() }, for: .touchUpInside)
        arrow.setContentHuggingPriority(.required, for: .horizontal)
        arrow.setContentCompressionResistancePriority(.required, for: .horizontal)
        return arrow
    }
}
