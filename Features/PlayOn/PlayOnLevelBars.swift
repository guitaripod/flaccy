import MidgarCore
import UIKit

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
