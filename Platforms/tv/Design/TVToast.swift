import FlaccyCore
import UIKit

/// A short line that says what just happened and leaves by itself, at the top of the TV or, where the tabs stand there, at its
/// foot.
final class TVToast: UIView {

    enum Style {
        case info
        case success
        case error

        var symbol: String {
            switch self {
            case .info: "info.circle.fill"
            case .success: "checkmark.circle.fill"
            case .error: "exclamationmark.triangle.fill"
            }
        }

        var tint: UIColor {
            switch self {
            case .info: TVColor.ink
            case .success: .systemGreen
            case .error: TVColor.warning
            }
        }
    }

    private static weak var current: TVToast?
    private static let shortest = 3.0
    private static let perCharacter = 0.055
    private let distance: CGFloat
    private var leaving: Task<Void, Never>?

    /// Where a message stands: in the middle, or beside what a page shows there.
    struct Place {
        var isAtFoot = false
        var offset: CGFloat = 0
        var width: CGFloat = 1300
    }

    static func show(_ message: String, style: Style, at place: Place, in window: UIWindow?) {
        guard let window, !message.isEmpty else { return }
        current?.leave()
        let toast = TVToast(message, style: style, comesFrom: place.isAtFoot ? 40 : -40)
        window.add(toast)
        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: window.centerXAnchor, constant: place.offset),
            place.isAtFoot
                ? toast.bottomAnchor.constraint(equalTo: window.bottomAnchor, constant: -TVMetrics.top)
                : toast.topAnchor.constraint(equalTo: window.topAnchor, constant: TVMetrics.top),
            toast.widthAnchor.constraint(lessThanOrEqualToConstant: place.width),
        ])
        current = toast
        toast.arrive(for: max(shortest, Double(message.count) * perCharacter + 1.5))
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    private init(_ message: String, style: Style, comesFrom distance: CGFloat) {
        self.distance = distance
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        let ground = UIVisualEffectView(effect: UIBlurEffect(style: .dark))
        ground.layer.cornerRadius = 36
        ground.layer.cornerCurve = .continuous
        ground.clipsToBounds = true
        ground.contentView.backgroundColor = UIColor(white: 0.08, alpha: 0.7)
        addSubview(ground)
        ground.pin(to: self)
        let icon = UIImageView(image: UIImage(systemName: style.symbol))
        icon.tintColor = style.tint
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 32, weight: .semibold)
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        let label = UILabel.tv(message, font: TVFont.caption, lines: 3)
        let row = UIStackView.tv(.horizontal, spacing: 20, alignment: .center, [icon, label])
        ground.contentView.addSubview(row)
        row.pin(to: ground.contentView, insets: NSDirectionalEdgeInsets(top: 22, leading: 34, bottom: 22, trailing: 40))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func arrive(for seconds: Double) {
        alpha = 0
        transform = CGAffineTransform(translationX: 0, y: distance)
        UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0) {
            self.alpha = 1
            self.transform = .identity
        }
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.leave()
        }
    }

    private func leave() {
        leaving?.cancel()
        UIView.animate(withDuration: 0.25) {
            self.alpha = 0
            self.transform = CGAffineTransform(translationX: 0, y: self.distance * 0.6)
        } completion: { _ in
            self.removeFromSuperview()
        }
    }
}
