import FlaccyCore
import UIKit

extension UIFont {

    /// Returns a Dynamic Type–scaled font anchored to the given text style, so fixed design sizes track the user's content size category.
    nonisolated static func scaled(_ style: UIFont.TextStyle, size: CGFloat, weight: UIFont.Weight) -> UIFont {
        UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: size, weight: weight))
    }

    /// The font of a text style in another weight. The size is the style's at the usual text size, since the metrics make
    /// it grow from there: growing one that has already grown makes a headline too big for the screen.
    nonisolated static func scaled(_ style: UIFont.TextStyle, weight: UIFont.Weight) -> UIFont {
        let usual = UITraitCollection(preferredContentSizeCategory: .large)
        return scaled(style, size: preferredFont(forTextStyle: style, compatibleWith: usual).pointSize, weight: weight)
    }

    /// Same as `scaled(_:size:weight:)` but capped at a maximum point size for space-constrained UI. The text size is the
    /// one in Settings, or that of `traits`.
    nonisolated static func scaled(
        _ style: UIFont.TextStyle, size: CGFloat, weight: UIFont.Weight, maxSize: CGFloat,
        compatibleWith traits: UITraitCollection? = nil
    ) -> UIFont {
        UIFontMetrics(forTextStyle: style).scaledFont(
            for: .systemFont(ofSize: size, weight: weight), maximumPointSize: maxSize, compatibleWith: traits
        )
    }
}

extension UIImage.SymbolConfiguration {

    /// A symbol as large as the words beside it, which stop growing at `maxSize`. A configuration made from the words'
    /// font grows with the reader's text size too, but forgets where that font stops, so the symbol runs out of its row.
    nonisolated static func scaled(
        _ style: UIFont.TextStyle, size: CGFloat, weight: UIImage.SymbolWeight, maxSize: CGFloat,
        compatibleWith traits: UITraitCollection? = nil
    ) -> UIImage.SymbolConfiguration {
        let words = UIFont.scaled(style, size: size, weight: .regular, maxSize: maxSize, compatibleWith: traits)
        return UIImage.SymbolConfiguration(pointSize: words.pointSize, weight: weight)
    }
}

final class ToastView {

    /// Shows `message` for as long as it takes to read and says it to a VoiceOver listener. What lies under the toast
    /// stays within reach.
    static func show(_ message: String, in view: UIView, style: Style = .info) {
        let (toast, _) = makeToast(message, in: view, style: style)
        toast.isUserInteractionEnabled = false
        present(toast, saying: message, for: ReadingPace.seconds(for: message))
    }

    /// An error toast that stays up long enough to act on and carries one
    /// button; tapping it dismisses the toast and runs `handler`.
    static func showAction(
        _ message: String, actionTitle: String, in view: UIView, style: Style = .error, handler: @escaping () -> Void
    ) {
        var toastRef: UIView?
        let action = UIAction { _ in
            if let toastRef { animateOut(toastRef) }
            handler()
        }
        let (toast, _) = makeToast(message, in: view, style: style, action: (actionTitle, action))
        toastRef = toast
        present(toast, saying: message, for: 10)
    }

    private static func present(_ toast: UIView, saying message: String, for seconds: TimeInterval) {
        animateIn(toast)
        UIAccessibility.post(
            notification: .announcement,
            argument: NSAttributedString(string: message, attributes: [.accessibilitySpeechQueueAnnouncement: true])
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { animateOut(toast) }
    }

    /// A toast that stays up while work runs and is retitled in place — its
    /// digits monospaced so a running count does not jitter the pill — until
    /// `finish` hands over to the ordinary toast that reports the result.
    static func showLive(_ message: String, in view: UIView) -> Live {
        let (toast, label) = makeToast(message, in: view, style: .info, isLive: true)
        label.font = UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .monospacedDigitSystemFont(ofSize: 14, weight: .medium))
        animateIn(toast)
        return Live(toast: toast, label: label, host: view)
    }

    final class Live {
        private let toast: UIView
        private let label: UILabel
        private weak var host: UIView?
        private var isFinished = false

        fileprivate init(toast: UIView, label: UILabel, host: UIView) {
            self.toast = toast
            self.label = label
            self.host = host
        }

        func update(_ message: String) {
            guard !isFinished else { return }
            label.text = message
        }

        func finish(_ message: String, style: Style) {
            guard !isFinished else { return }
            isFinished = true
            ToastView.animateOut(toast)
            guard let host else { return }
            ToastView.show(message, in: host, style: style)
        }

        /// Takes the running toast away without a result of its own, for work that reports somewhere else.
        func dismiss() {
            guard !isFinished else { return }
            isFinished = true
            ToastView.animateOut(toast)
        }
    }

    /// A toast as `view` holds it: a live one keeps its place until its work is done, any other gives way to the next.
    private final class Pill: UIView {
        var isLive = false
        var isLeaving = false
    }

    /// Takes away the toast a new one replaces, and answers how far down the new one starts to clear a live toast.
    private static func makeRoom(in view: UIView) -> CGFloat {
        let pills = view.subviews.compactMap { $0 as? Pill }.filter { !$0.isLeaving }
        for pill in pills where !pill.isLive { animateOut(pill) }
        return pills.filter(\.isLive).reduce(8) { $0 + $1.bounds.height + 8 }
    }

    private static func makeToast(
        _ message: String, in view: UIView, style: Style, action: (title: String, action: UIAction)? = nil, isLive: Bool = false
    ) -> (UIView, UILabel) {
        let top = makeRoom(in: view)
        let toast = Pill()
        toast.isLive = isLive
        toast.layer.themedCornerRadius = 14
        toast.layer.cornerCurve = .continuous
        toast.layer.shadowColor = UIColor.black.cgColor
        toast.layer.shadowOpacity = 0.16
        toast.layer.shadowOffset = CGSize(width: 0, height: 6)
        toast.layer.shadowRadius = 16
        toast.alpha = 0
        toast.translatesAutoresizingMaskIntoConstraints = false

        let contentHost = makeBackground(for: toast, style: style)

        let icon = UIImageView(image: UIImage(systemName: style.icon))
        icon.tintColor = style.accentColor
        icon.translatesAutoresizingMaskIntoConstraints = false

        let label = UILabel()
        label.text = message
        label.font = .scaled(.footnote, size: 14, weight: .medium)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .flaccyLabel
        label.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [icon, label])
        if let action {
            stack.addArrangedSubview(holder(of: actionButton(title: action.title, action: action.action)))
        }
        stack.spacing = 8
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentHost.addSubview(stack)
        view.addSubview(toast)

        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 20),
            icon.heightAnchor.constraint(equalToConstant: 20),
            stack.leadingAnchor.constraint(equalTo: toast.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: toast.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: toast.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: toast.bottomAnchor, constant: -12),
            toast.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toast.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: top),
            toast.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            toast.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 20),
            toast.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -20),
            toast.widthAnchor.constraint(lessThanOrEqualToConstant: readableWidth),
        ])
        if action != nil {
            let fills = toast.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20)
            fills.priority = .defaultHigh
            fills.isActive = true
        }
        return (toast, label)
    }

    /// The widest a toast gets, so that its lines are easy to read however wide the window.
    private static let readableWidth: CGFloat = 540

    /// Holds the button in a plain view. A stack that finds two texts side by side gives neither more than half its width,
    /// which kept a notice with a button to a column 80 points wide on every screen.
    private static func holder(of button: UIButton) -> UIView {
        let holder = UIView()
        button.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: holder.topAnchor), button.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            button.leadingAnchor.constraint(equalTo: holder.leadingAnchor), button.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
        ])
        return holder
    }

    private static func actionButton(title: String, action: UIAction) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 4)
        config.baseForegroundColor = .flaccyLabel
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .scaled(.footnote, size: 14, weight: .bold)
            return attributes
        }
        let button = UIButton(configuration: config, primaryAction: action)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .horizontal)
        return button
    }

    /// Installs a Liquid Glass backing inside the toast (solid fill under
    /// Reduce Transparency) and returns the view that should host content.
    private static func makeBackground(for toast: UIView, style: Style) -> UIView {
        guard !UIAccessibility.isReduceTransparencyEnabled else {
            toast.backgroundColor = .flaccySecondaryBackground
            return toast
        }
        let glass = LiquidGlass.view(cornerRadius: 14, tint: style.accentColor.withAlphaComponent(0.25))
        glass.translatesAutoresizingMaskIntoConstraints = false
        toast.addSubview(glass)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: toast.topAnchor),
            glass.leadingAnchor.constraint(equalTo: toast.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: toast.trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: toast.bottomAnchor),
        ])
        return glass.contentView
    }

    private static func animateIn(_ toast: UIView) {
        guard !UIAccessibility.isReduceMotionEnabled else {
            UIView.animate(withDuration: 0.2) { toast.alpha = 1 }
            return
        }
        toast.transform = CGAffineTransform(translationX: 0, y: -16).scaledBy(x: 0.92, y: 0.92)
        let animator = UIViewPropertyAnimator(duration: 0.42, dampingRatio: 0.72) {
            toast.alpha = 1
            toast.transform = .identity
        }
        animator.startAnimation()
    }

    private static func animateOut(_ toast: UIView) {
        if let pill = toast as? Pill {
            guard !pill.isLeaving else { return }
            pill.isLeaving = true
        }
        let animations = {
            toast.alpha = 0
            if !UIAccessibility.isReduceMotionEnabled {
                toast.transform = CGAffineTransform(translationX: 0, y: -12).scaledBy(x: 0.94, y: 0.94)
            }
        }
        let animator = UIViewPropertyAnimator(duration: 0.24, dampingRatio: 1, animations: animations)
        animator.addCompletion { _ in toast.removeFromSuperview() }
        animator.startAnimation()
    }

    enum Style {
        case success
        case error
        case info

        var accentColor: UIColor {
            switch self {
            case .success: .systemGreen
            case .error: .systemRed
            case .info: .flaccySecondaryLabel
            }
        }

        var icon: String {
            switch self {
            case .success: "checkmark.circle.fill"
            case .error: "exclamationmark.triangle.fill"
            case .info: "info.circle.fill"
            }
        }
    }
}
