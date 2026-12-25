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
        let height = metrics.todayHeight(of: "", traits: traits)
        var y = safeAreaInsets.top
        for block in Self.today(metrics, height: height, isReversed: effectiveUserInterfaceLayoutDirection == .rightToLeft) {
            block.frame.origin.y += y
            addSubview(block)
            blocks.append(block)
        }
        y += height + 20
        for place in 0..<5 { add(CGRect(x: metrics.leading + CGFloat(place) * 92, y: y, width: 84, height: DiscoverChipsRow.height), radius: DiscoverChipsRow.height / 2) }
        y += DiscoverChipsRow.height + 24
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
        let place = isReversed ? CGRect(x: bounds.width - frame.maxX, y: frame.minY, width: frame.width, height: frame.height) : frame
        let block = Self.block(place, radius: radius)
        addSubview(block)
        blocks.append(block)
    }

    private func breathe() {
        DiscoverBreath.begin(in: blocks.filter { !($0 is DiscoverTodayVeil) }.map(\.layer))
    }

    /// The top of the page: the outline of today's album and, on a stage, the places of the lists beside it.
    static func today(_ metrics: DiscoverMetrics, height: CGFloat, isReversed: Bool) -> [UIView] {
        let front = metrics.front
        let width = front.hasStage ? front.today : metrics.usable
        let veil = DiscoverTodayVeil.card(DiscoverTodayView.Stance(in: CGSize(width: width, height: height), on: front, fold: metrics.foldAcrossToday))
        veil.frame = CGRect(x: metrics.leading, y: 0, width: width, height: height)
        var blocks: [UIView] = [veil]
        for list in 0..<(front.hasStage ? front.lists : 0) {
            let x = metrics.leading + front.today + front.gap + CGFloat(list) * (front.list + front.gap)
            for place in 0..<front.places {
                let frame = CGRect(x: x, y: Discover.Board.placeHeight * CGFloat(place) + 44, width: front.list, height: Discover.Board.placeHeight - 12)
                blocks.append(block(frame, radius: 10))
            }
        }
        if isReversed { blocks.forEach { $0.frame.origin.x = metrics.width - $0.frame.maxX } }
        return blocks
    }

    private static func block(_ frame: CGRect, radius: CGFloat) -> UIView {
        let block = UIView(frame: frame)
        block.backgroundColor = .flaccyTertiaryFill
        block.layer.cornerRadius = radius
        block.layer.cornerCurve = .continuous
        return block
    }
}
