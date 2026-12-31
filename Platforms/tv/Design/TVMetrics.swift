import UIKit

/// The ten-foot layout's numbers, in points on the 1920 by 1080 canvas.
enum TVMetrics {
    static let side: CGFloat = 90
    static let top: CGFloat = 60
    /// What the sides leave of the canvas.
    static let room: CGFloat = 1920 - side * 2
    static let sectionSpacing: CGFloat = 56
    static let itemSpacing: CGFloat = 44
    static let rowSpacing: CGFloat = 52
    static let captionHeight: CGFloat = 104
    static let coverCorner: CGFloat = 14
    static let panelCorner: CGFloat = 32
    static let trackRowHeight: CGFloat = 88

    enum Duration {
        static let focus: TimeInterval = 0.2
        static let fade: TimeInterval = 0.35
        static let scene: TimeInterval = 0.8
    }
}

/// The font roles of the TV screens, from the system's text styles so they follow the Apple TV's text size.
enum TVFont {
    static var hero: UIFont { bold(.title1) }
    static var title: UIFont { bold(.title2) }
    static var section: UIFont { bold(.headline) }
    static var button: UIFont { bold(.callout) }
    static var body: UIFont { .preferredFont(forTextStyle: .body) }
    static var bodyBold: UIFont { bold(.body) }
    static var card: UIFont { bold(.caption1) }
    static var caption: UIFont { .preferredFont(forTextStyle: .caption1) }
    static var small: UIFont { .preferredFont(forTextStyle: .caption2) }
    static var kicker: UIFont { bold(.caption1) }

    static var clock: UIFont {
        .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .medium)
    }

    static var code: UIFont {
        .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .medium)
    }

    static func bold(_ style: UIFont.TextStyle) -> UIFont {
        let base = UIFont.preferredFont(forTextStyle: style)
        guard let descriptor = base.fontDescriptor.withSymbolicTraits(.traitBold) else { return base }
        return UIFont(descriptor: descriptor, size: 0)
    }
}

enum TVColor {
    static let ground = UIColor(red: 0.035, green: 0.035, blue: 0.055, alpha: 1)
    static let platter = UIColor(white: 1, alpha: 0.09)
    static let focused = UIColor.white
    static let ink = UIColor.white
    static let secondInk = UIColor(white: 1, alpha: 0.72)
    static let focusedInk = UIColor(white: 0.06, alpha: 1)
    static let focusedSecondInk = UIColor(white: 0.06, alpha: 0.66)
    static let accent = UIColor(named: "AccentColor") ?? .systemPink
    static let love = UIColor.systemPink
    static let warning = UIColor.systemOrange

    /// Flaccy's own colours, those of its icon, wherever there is no cover to take some from.
    static let brand = ArtworkPalette(colors: [
        UIColor(red: 1, green: 0.48, blue: 0.24, alpha: 1), UIColor(red: 1, green: 0.76, blue: 0.29, alpha: 1),
        UIColor(red: 1, green: 0.3, blue: 0.43, alpha: 1), UIColor(red: 0.62, green: 0.2, blue: 0.5, alpha: 1),
    ])
}

extension UILabel {
    /// A label for the TV: its words keep the text size the person chose, over as many lines as given.
    static func tv(_ text: String? = nil, font: UIFont, color: UIColor = TVColor.ink, lines: Int = 1, alignment: NSTextAlignment = .natural) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = font
        label.textColor = color
        label.numberOfLines = lines
        label.textAlignment = alignment
        label.adjustsFontForContentSizeCategory = true
        return label
    }
}

extension UIStackView {
    static func tv(_ axis: NSLayoutConstraint.Axis, spacing: CGFloat, alignment: UIStackView.Alignment = .fill, _ views: [UIView]) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = axis
        stack.spacing = spacing
        stack.alignment = alignment
        return stack
    }
}

extension UIView {
    func pin(to other: UIView, insets: NSDirectionalEdgeInsets = .zero) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: other.topAnchor, constant: insets.top),
            bottomAnchor.constraint(equalTo: other.bottomAnchor, constant: -insets.bottom),
            leadingAnchor.constraint(equalTo: other.leadingAnchor, constant: insets.leading),
            trailingAnchor.constraint(equalTo: other.trailingAnchor, constant: -insets.trailing),
        ])
    }

    func add(_ views: UIView...) {
        for view in views {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
    }
}
