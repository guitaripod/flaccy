import FlaccyCore
import UIKit

/// The outline of today's album in soft blocks: its cover, its name, its story and its buttons, each where the card will have
/// them. It stands in the page's skeleton, then where the catalogue is still on its way, and last on the card itself until
/// what the card says is there, so the three pass into one another and the words come in once.
final class DiscoverTodayVeil: UIView {

    private let stance: DiscoverTodayView.Stance
    private let tint: UIColor
    private var blocks: [UIView] = []
    private var drawn = CGSize.zero

    init(_ stance: DiscoverTodayView.Stance, tint: UIColor) {
        self.stance = stance
        self.tint = tint
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        layer.cornerRadius = DiscoverTodayView.radius
        layer.cornerCurve = .continuous
        clipsToBounds = true
    }

    /// The outline on a card of its own, for a place where today's album is not yet.
    static func card(_ stance: DiscoverTodayView.Stance) -> DiscoverTodayVeil {
        let veil = DiscoverTodayVeil(stance, tint: .flaccyTertiaryFill)
        veil.backgroundColor = .flaccyQuaternaryFill
        return veil
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != drawn, bounds.width > 0 else { return }
        drawn = bounds.size
        blocks.forEach { $0.removeFromSuperview() }
        let isReversed = effectiveUserInterfaceLayoutDirection == .rightToLeft
        blocks = DiscoverTodayView.outline(stance, in: bounds.size, traits: traitCollection).map { part in
            var frame = part.frame
            if isReversed { frame.origin.x = bounds.width - frame.maxX }
            let block = UIView(frame: frame)
            block.backgroundColor = tint
            block.layer.cornerRadius = part.radius
            block.layer.cornerCurve = .continuous
            addSubview(block)
            return block
        }
        DiscoverBreath.begin(in: blocks.map(\.layer))
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { DiscoverBreath.begin(in: blocks.map(\.layer)) }
    }
}
