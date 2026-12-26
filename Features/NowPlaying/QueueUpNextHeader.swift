import UIKit

/// The line over what plays next: how much of it there is, and what a person does to all of it at once. In the player's
/// own page, where the action row has stepped out of the way, it carries shuffle and repeat too.
final class QueueUpNextHeader: UIView {

    private let isRoomy: Bool
    private let summaryLabel = UILabel()
    private let shuffleButton = UIButton(type: .system)
    private let repeatButton = UIButton(type: .system)
    private let clearButton = UIButton(type: .system)
    private var rowLeading: NSLayoutConstraint?
    private var rowTrailing: NSLayoutConstraint?

    private static let margin: CGFloat = 28

    var canClear = true {
        didSet {
            clearButton.isEnabled = canClear
            clearButton.alpha = canClear ? 1 : 0.35
        }
    }

    init(isRoomy: Bool) {
        self.isRoomy = isRoomy
        super.init(frame: .zero)
        let titleLabel = UILabel()
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        summaryLabel.adjustsFontForContentSizeCategory = true
        summaryLabel.adjustsFontSizeToFitWidth = true
        summaryLabel.minimumScaleFactor = 0.8
        configureClear()
        let row: UIStackView
        if isRoomy {
            titleLabel.text = String(localized: "Up Next")
            titleLabel.font = .scaled(.headline, size: 19, weight: .bold)
            titleLabel.textColor = .white
            titleLabel.accessibilityTraits = .header
            summaryLabel.font = .scaled(.caption1, size: 13, weight: .medium)
            summaryLabel.textColor = .white.withAlphaComponent(0.55)
            let words = UIStackView(arrangedSubviews: [titleLabel, summaryLabel])
            words.axis = .vertical
            words.spacing = 1
            configureModes()
            let buttons = UIStackView(arrangedSubviews: [shuffleButton, repeatButton, clearButton])
            buttons.spacing = 8
            row = UIStackView(arrangedSubviews: [words, buttons])
            row.alignment = .center
            row.spacing = 12
        } else {
            titleLabel.text = String(localized: "Up Next").localizedUppercase
            titleLabel.font = .scaled(.caption1, size: 12, weight: .semibold)
            titleLabel.textColor = .white.withAlphaComponent(0.5)
            titleLabel.setContentHuggingPriority(.required, for: .horizontal)
            summaryLabel.font = .scaled(.caption1, size: 12, weight: .medium)
            summaryLabel.textColor = .white.withAlphaComponent(0.35)
            row = UIStackView(arrangedSubviews: [titleLabel, summaryLabel, clearButton])
            row.alignment = .lastBaseline
            row.spacing = 8
        }
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let rowLeading = row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.margin)
        let rowTrailing = row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.margin)
        self.rowLeading = rowLeading
        self.rowTrailing = rowTrailing
        NSLayoutConstraint.activate([
            rowLeading,
            rowTrailing,
            isRoomy
                ? row.centerYAnchor.constraint(equalTo: centerYAnchor)
                : row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        stepBesideStatus()
        super.layoutSubviews()
    }

    /// Keeps the words and the buttons beside the iPhone Duo's clock and battery where the page rises into their corner.
    /// Read again on every pass, since the system reports that corner late and may move it.
    private func stepBesideStatus() {
        let room = AdaptiveLayout.roomBeside(activeOcclusionFrames, in: bounds)
        let isRightToLeft = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let leading = max(isRightToLeft ? room.right : room.left, Self.margin)
        let trailing = max(isRightToLeft ? room.left : room.right, Self.margin)
        if rowLeading?.constant != leading { rowLeading?.constant = leading }
        if rowTrailing?.constant != -trailing { rowTrailing?.constant = -trailing }
    }

    func height(compatibleWith traits: UITraitCollection) -> CGFloat {
        guard isRoomy else { return 40 }
        return min(max(UIFontMetrics(forTextStyle: .headline).scaledValue(for: 60, compatibleWith: traits), 60), 110)
    }

    func setSummary(_ text: String?) {
        if summaryLabel.text != text { summaryLabel.text = text }
    }

    /// Shows what shuffle and repeat are set to.
    func refreshModes() {
        guard isRoomy else { return }
        let player = AudioPlayer.shared
        shuffleButton.accessibilityValue = player.shuffleEnabled ? String(localized: "On") : String(localized: "Off")
        light(shuffleButton, player.shuffleEnabled)
        let once = player.repeatMode == .one
        repeatButton.setImage(Self.icon(once ? "repeat.1" : "repeat"), for: .normal)
        repeatButton.accessibilityValue = switch player.repeatMode {
        case .off: String(localized: "Off")
        case .all: String(localized: "All")
        case .one: String(localized: "One")
        }
        light(repeatButton, player.repeatMode != .off)
    }

    private func light(_ button: UIButton, _ isOn: Bool) {
        button.tintColor = isOn ? .black : .white.withAlphaComponent(0.8)
        button.backgroundColor = isOn ? .white.withAlphaComponent(0.92) : .white.withAlphaComponent(0.12)
    }

    private func configureModes() {
        shape(shuffleButton, icon: "shuffle", label: String(localized: "Shuffle"))
        shuffleButton.accessibilityIdentifier = "queue.shuffle"
        shuffleButton.addAction(UIAction { _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            AudioPlayer.shared.toggleShuffle()
        }, for: .touchUpInside)
        shape(repeatButton, icon: "repeat", label: String(localized: "Repeat"))
        repeatButton.accessibilityIdentifier = "queue.repeat"
        repeatButton.addAction(UIAction { _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            AudioPlayer.shared.cycleRepeatMode()
        }, for: .touchUpInside)
        refreshModes()
    }

    private func configureClear() {
        if isRoomy {
            shape(clearButton, icon: "trash", label: String(localized: "Clear up next"))
            clearButton.tintColor = .white.withAlphaComponent(0.8)
            clearButton.backgroundColor = .white.withAlphaComponent(0.12)
        } else {
            var words = UIButton.Configuration.plain()
            words.title = String(localized: "Clear")
            words.setWords(.caption1, size: 12, weight: .semibold)
            words.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 0)
            clearButton.configuration = words
            clearButton.tintColor = .white.withAlphaComponent(0.55)
            clearButton.accessibilityLabel = String(localized: "Clear up next")
        }
        clearButton.showsMenuAsPrimaryAction = true
        clearButton.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { completion in
                let title = String(localized: "Remove \(AudioPlayer.shared.upNext.count) Tracks")
                completion([
                    UIAction(title: title, image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                        AudioPlayer.shared.clearUpNext()
                    },
                ])
            },
        ])
        clearButton.setContentHuggingPriority(.required, for: .horizontal)
        clearButton.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    private func shape(_ button: UIButton, icon: String, label: String) {
        button.setImage(Self.icon(icon), for: .normal)
        button.accessibilityLabel = label
        button.layer.cornerRadius = 19
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 38),
            button.heightAnchor.constraint(equalToConstant: 38),
        ])
    }

    private static func icon(_ name: String) -> UIImage? {
        UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
    }
}
