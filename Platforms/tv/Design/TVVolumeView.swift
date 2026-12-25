import FlaccyCore
import UIKit

/// Flaccy's own level on this Apple TV, in the corner for a moment whenever it is turned: often from another room, so whoever
/// sits in front of the television sees what happened to the sound. The far corner is the system's, which names every
/// new song there, and where the tabs stand at the top the level goes to the foot.
final class TVVolumeView: UIView {

    private static weak var current: TVVolumeView?
    private static let stays: Duration = .seconds(2.5)
    private static let length: CGFloat = 260

    private let icon = UIImageView()
    private let track = UIView()
    private let fill = UIView()
    private let label = UILabel.tv(font: TVFont.clock, alignment: .right)
    private var filled: NSLayoutConstraint?
    private var leaving: Task<Void, Never>?

    static func show(_ level: Double, atFoot: Bool, in window: UIWindow?) {
        guard let window else { return }
        let view = current ?? arrive(atFoot: atFoot, in: window)
        view.set(level)
        if view.alpha == 0 { UIView.animate(withDuration: TVMetrics.Duration.focus) { view.alpha = 1 } }
        view.leaveLater()
    }

    static func words(_ level: Double) -> String {
        level.formatted(.percent.precision(.fractionLength(0)))
    }

    static func symbol(_ level: Double) -> String {
        switch level {
        case ..<0.005: "speaker.slash.fill"
        case ..<0.34: "speaker.wave.1.fill"
        case ..<0.67: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }

    private static func arrive(atFoot: Bool, in window: UIWindow) -> TVVolumeView {
        let view = TVVolumeView(frame: .zero)
        window.add(view)
        NSLayoutConstraint.activate([
            atFoot
                ? view.bottomAnchor.constraint(equalTo: window.bottomAnchor, constant: -TVMetrics.top)
                : view.topAnchor.constraint(equalTo: window.topAnchor, constant: TVMetrics.top),
            view.leadingAnchor.constraint(equalTo: window.leadingAnchor, constant: TVMetrics.side),
        ])
        current = view
        view.alpha = 0
        return view
    }

    private override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        let ground = UIVisualEffectView(effect: UIBlurEffect(style: .dark))
        ground.layer.cornerRadius = 36
        ground.layer.cornerCurve = .continuous
        ground.clipsToBounds = true
        ground.contentView.backgroundColor = UIColor(white: 0.08, alpha: 0.7)
        addSubview(ground)
        ground.pin(to: self)
        icon.tintColor = TVColor.ink
        icon.contentMode = .center
        icon.semanticContentAttribute = .playback
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 32, weight: .semibold)
        track.backgroundColor = UIColor(white: 1, alpha: 0.24)
        track.layer.cornerRadius = 6
        track.clipsToBounds = true
        fill.backgroundColor = TVColor.ink
        track.add(fill)
        let row = UIStackView.tv(.horizontal, spacing: 22, alignment: .center, [icon, track, label])
        row.semanticContentAttribute = .playback
        track.semanticContentAttribute = .playback
        ground.contentView.addSubview(row)
        row.pin(to: ground.contentView, insets: NSDirectionalEdgeInsets(top: 22, leading: 34, bottom: 22, trailing: 34))
        label.text = Self.words(1)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 56),
            track.widthAnchor.constraint(equalToConstant: Self.length),
            track.heightAnchor.constraint(equalToConstant: 12),
            label.widthAnchor.constraint(greaterThanOrEqualToConstant: ceil(label.intrinsicContentSize.width)),
            fill.leftAnchor.constraint(equalTo: track.leftAnchor),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
        ])
        let width = fill.widthAnchor.constraint(equalToConstant: 0)
        width.isActive = true
        filled = width
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func set(_ level: Double) {
        icon.image = UIImage(systemName: Self.symbol(level))
        label.text = Self.words(level)
        filled?.constant = Self.length * min(max(level, 0), 1)
        if alpha == 0 { return layoutIfNeeded() }
        UIView.animate(withDuration: TVMetrics.Duration.focus, delay: 0, options: .beginFromCurrentState) { self.layoutIfNeeded() }
    }

    private func leaveLater() {
        leaving?.cancel()
        leaving = Task { [weak self] in
            try? await Task.sleep(for: Self.stays)
            guard !Task.isCancelled, let self else { return }
            self.say()
            self.leave()
        }
    }

    /// Spoken once the level rests, not for every step of a finger on the way there.
    private func say() {
        UIAccessibility.post(notification: .announcement, argument: [String(localized: "Volume"), label.text ?? ""].joinedByDots())
    }

    private func leave() {
        if Self.current === self { Self.current = nil }
        UIView.animate(withDuration: TVMetrics.Duration.fade) {
            self.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
        }
    }
}
