import FlaccyCore
import UIKit

/// The shape of Discover's page while its first files are on their way: today's album, the chips and the first shelves as
/// soft blocks that breathe in a wave. It waits a moment before it shows, so a quick answer goes straight to the page.
final class DiscoverSkeletonView: UIView {

    private static let patience: TimeInterval = 0.25
    private var blocks: [UIView] = []
    private var pending: DispatchWorkItem?

    override init(frame: CGRect) {
        super.init(frame: frame)
        alpha = 0
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Draws the page as `metrics` would lay it out.
    func show(_ metrics: DiscoverMetrics, traits: UITraitCollection) {
        blocks.forEach { $0.removeFromSuperview() }
        blocks = []
        let front = metrics.front
        let height = metrics.todayHeight(of: "", traits: traits)
        var y = safeAreaInsets.top + 8
        add(CGRect(x: metrics.leading, y: y, width: front.hasStage ? front.today : metrics.usable, height: height), radius: 24)
        if front.hasStage {
            var x = metrics.leading + front.today + front.gap
            for _ in 0..<front.lists {
                for place in 0..<front.places {
                    add(CGRect(x: x, y: y + Discover.Board.placeHeight * CGFloat(place) + 44, width: front.list, height: Discover.Board.placeHeight - 12), radius: 10)
                }
                x += front.list + front.gap
            }
        }
        y += height + 20
        for place in 0..<5 { add(CGRect(x: metrics.leading + CGFloat(place) * 92, y: y, width: 84, height: DiscoverChipsCell.height), radius: DiscoverChipsCell.height / 2) }
        y += DiscoverChipsCell.height + 24
        while y < bounds.height {
            add(CGRect(x: metrics.leading, y: y, width: 170, height: 22), radius: 6)
            var x = metrics.leading
            while x < bounds.width {
                add(CGRect(x: x, y: y + metrics.header + DiscoverMetrics.gapUnderHeader, width: metrics.cover, height: metrics.cover), radius: 10)
                x += metrics.cover + metrics.between
            }
            y += metrics.header + DiscoverMetrics.gapUnderHeader + metrics.card + 30
        }
        if alpha > 0 { breathe() }
    }

    func appear() {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            UIView.animate(withDuration: 0.3) { self.alpha = 1 }
            breathe()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience, execute: work)
    }

    /// Fades out under the page as it arrives.
    func dismiss() {
        pending?.cancel()
        guard alpha > 0 else { return removeFromSuperview() }
        UIView.animate(withDuration: 0.25, animations: { self.alpha = 0 }, completion: { _ in self.removeFromSuperview() })
    }

    /// Mirrored for a page that is read from the right.
    private func add(_ frame: CGRect, radius: CGFloat) {
        let isReversed = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let block = UIView(frame: isReversed ? CGRect(x: bounds.width - frame.maxX, y: frame.minY, width: frame.width, height: frame.height) : frame)
        block.backgroundColor = .flaccyTertiaryFill
        block.layer.cornerRadius = radius
        block.layer.cornerCurve = .continuous
        addSubview(block)
        blocks.append(block)
    }

    private func breathe() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let now = CACurrentMediaTime()
        for (place, block) in blocks.enumerated() {
            let pulse = CABasicAnimation(keyPath: "opacity")
            (pulse.fromValue, pulse.toValue, pulse.duration) = (1, 0.45, 0.8)
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pulse.beginTime = now + Double(place) * 0.04
            pulse.fillMode = .backwards
            block.layer.add(pulse, forKey: "breathe")
        }
    }
}
