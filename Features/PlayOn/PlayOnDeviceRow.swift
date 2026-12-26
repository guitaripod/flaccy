import FlaccyCore
import MidgarCore
import UIKit

/// One device in the Play On sheet: its kind in a tile that fills with the accent when it is the one the music is on, its name,
/// what it plays, and on the trailing edge moving bars while it plays, a check when it is chosen, or a spinner while the music
/// moves to it.
final class PlayOnDeviceRow: UIControl {

    struct Model: Equatable {
        var name: String
        var status: String
        var symbol: String
        var isChosen: Bool
        var isPlaying: Bool
        var isMovingHere: Bool
        var canPlayHere = false
    }

    /// The person wants this device's music on the one in their hand.
    var onPlayHere: (() -> Void)?

    private let tile = UIView()
    private let icon = UIImageView()
    private let nameLabel = UILabel()
    private let statusLabel = UILabel()
    private let bars = PlayOnLevelBars()
    private let check = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let playHere = UIButton(type: .system)
    private(set) var model: Model?

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        backgroundColor = .flaccySecondaryGroupedBackground
        layer.cornerRadius = 18
        layer.cornerCurve = .continuous
        isAccessibilityElement = true
        accessibilityTraits = .button

        tile.layer.cornerRadius = 12
        tile.layer.cornerCurve = .continuous
        tile.isUserInteractionEnabled = false
        icon.contentMode = .scaleAspectFit
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        icon.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(icon)

        nameLabel.font = .scaled(.body, size: 17, weight: .semibold)
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.numberOfLines = 2
        statusLabel.font = .scaled(.footnote, size: 13, weight: .regular)
        statusLabel.textColor = .flaccySecondaryLabel
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.numberOfLines = 2

        playHere.configuration = .playHere()
        playHere.addAction(UIAction { [weak self] _ in self?.onPlayHere?() }, for: .touchUpInside)

        let labels = UIStackView(arrangedSubviews: [nameLabel, statusLabel, playHere])
        labels.axis = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        labels.setCustomSpacing(8, after: statusLabel)

        check.tintColor = .tintColor
        check.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        check.keepOwnWidth()
        spinner.hidesWhenStopped = true

        let trailing = UIStackView(arrangedSubviews: [bars, spinner, check])
        trailing.spacing = 10
        trailing.alignment = .center

        let row = UIStackView(arrangedSubviews: [tile, labels, trailing])
        row.spacing = 14
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: 44),
            tile.heightAnchor.constraint(equalToConstant: 44),
            icon.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 68),
        ])
    }

    func apply(_ model: Model) {
        guard model != self.model else { return }
        self.model = model
        nameLabel.text = model.name
        statusLabel.text = model.status
        icon.image = UIImage(systemName: model.symbol)
        tile.backgroundColor = model.isChosen ? .tintColor : .flaccyTertiaryFill
        icon.tintColor = model.isChosen ? .flaccyOnAccent : .flaccyLabel
        check.isHidden = !model.isChosen || model.isMovingHere
        bars.isHidden = !model.isPlaying || model.isMovingHere
        bars.setAnimating(model.isPlaying && !model.isMovingHere)
        if model.isMovingHere { spinner.startAnimating() } else { spinner.stopAnimating() }
        accessibilityLabel = model.name
        accessibilityValue = model.status
        accessibilityTraits = model.isChosen ? [.button, .selected] : .button
        playHere.isHidden = !model.canPlayHere
        accessibilityCustomActions = model.canPlayHere ? [
            UIAccessibilityCustomAction(name: PlayOnCopy.playHere) { [weak self] _ in
                self?.onPlayHere?()
                return true
            },
        ] : nil
    }

    /// The whole row is one control but for the button that brings its music here, which takes a little more than its own shape.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard super.hitTest(point, with: event) != nil else { return nil }
        let reach = playHere.convert(playHere.bounds, to: self).insetBy(dx: -8, dy: -6)
        return !playHere.isHidden && reach.contains(point) ? playHere : self
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.18) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity
                self.alpha = self.isHighlighted ? 0.85 : 1
            }
        }
    }
}

/// Three bars that rise and fall while a device plays; still bars when Reduce Motion is on.
final class PlayOnLevelBars: UIView {

    private let bars = (0..<3).map { _ in CALayer() }
    private var animating = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        for bar in bars { layer.addSublayer(bar) }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 16),
            heightAnchor.constraint(equalToConstant: 16),
        ])
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width: CGFloat = 3.5
        let gap = (bounds.width - width * 3) / 2
        for (index, bar) in bars.enumerated() {
            bar.anchorPoint = CGPoint(x: 0.5, y: 1)
            bar.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height)
            bar.position = CGPoint(x: CGFloat(index) * (width + gap) + width / 2, y: bounds.height)
            bar.cornerRadius = width / 2
            bar.backgroundColor = tintColor.cgColor
        }
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        for bar in bars { bar.backgroundColor = tintColor.cgColor }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, animating else { return }
        animating = false
        setAnimating(true)
    }

    func setAnimating(_ on: Bool) {
        guard on != animating else { return }
        animating = on
        for (index, bar) in bars.enumerated() {
            bar.removeAllAnimations()
            guard on, !UIAccessibility.isReduceMotionEnabled else {
                bar.transform = CATransform3DMakeScale(1, [0.55, 0.9, 0.7][index], 1)
                continue
            }
            let pulse = CABasicAnimation(keyPath: "transform.scale.y")
            pulse.preferredFrameRateRange = MidgarFrameRate.drift.range()
            pulse.fromValue = 0.3
            pulse.toValue = 1
            pulse.duration = [0.42, 0.55, 0.36][index]
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            bar.add(pulse, forKey: "pulse")
        }
    }
}
