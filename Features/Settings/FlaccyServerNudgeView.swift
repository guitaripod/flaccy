import UIKit

/// The footer of Settings > Servers for a person with no server: the invitation, the way into the setup guide,
/// and a close button.
final class FlaccyServerNudgeView: UIView {

    private let onClose: () -> Void
    private let onGuide: () -> Void

    init(onClose: @escaping () -> Void, onGuide: @escaping () -> Void) {
        self.onClose = onClose
        self.onGuide = onGuide
        super.init(frame: .zero)
        let label = UILabel()
        label.text = FlaccyServerNudge.text
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .flaccySecondaryLabel
        label.numberOfLines = 0

        var guideConfiguration = UIButton.Configuration.plain()
        guideConfiguration.title = String(localized: "Set Up Flaccy Server")
        guideConfiguration.image = UIImage(systemName: "desktopcomputer")
        guideConfiguration.imagePadding = 6
        guideConfiguration.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)
        let guide = UIButton(configuration: guideConfiguration)
        guide.contentHorizontalAlignment = .leading
        guide.accessibilityHint = String(localized: "Opens three steps from a computer to this device")
        guide.accessibilityIdentifier = "settings.serversNudge.guide"
        guide.addAction(UIAction { [weak self] _ in self?.onGuide() }, for: .touchUpInside)

        var closeConfiguration = UIButton.Configuration.plain()
        closeConfiguration.image = UIImage(systemName: "xmark.circle.fill")
        closeConfiguration.baseForegroundColor = .flaccyTertiaryLabel
        let close = UIButton(configuration: closeConfiguration)
        close.accessibilityLabel = String(localized: "Close")
        close.accessibilityHint = String(localized: "Hides this suggestion for good")
        close.accessibilityIdentifier = "settings.serversNudge.close"
        close.addAction(UIAction { [weak self] _ in self?.onClose() }, for: .touchUpInside)
        close.setContentHuggingPriority(.required, for: .horizontal)

        let actions = UIStackView(arrangedSubviews: [guide, UIView(), close])
        actions.alignment = .center
        actions.spacing = 8

        for view in [label, actions] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            label.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor, constant: -8),
            actions.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 6),
            actions.leadingAnchor.constraint(equalTo: label.leadingAnchor, constant: -4),
            actions.trailingAnchor.constraint(equalTo: label.trailingAnchor, constant: 6),
            actions.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
        accessibilityIdentifier = "settings.serversNudge"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// A label with room around its text, for the small Sync badge.
final class PaddedBadgeLabel: UILabel {

    private let insets = UIEdgeInsets(top: 2, left: 8, bottom: 2, right: 8)

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + insets.left + insets.right, height: size.height + insets.top + insets.bottom)
    }
}
