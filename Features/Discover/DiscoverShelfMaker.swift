import FlaccyCore
import MidgarCore
import UIKit

/// The shelves of Discover's page, each kept from when it is first wanted and made before it is scrolled to: a cover at a
/// time, one step a frame, on a bench nobody sees. A shelf made as it came on screen held the page up for all its covers at
/// once.
final class DiscoverShelfMaker: NSObject {

    private var shelves: [Discover.ShelfKind: DiscoverShelfView] = [:]
    /// The shelves that wait to be made or told of something new, the next one first.
    private var waiting: [Discover.ShelfKind] = []
    /// What else is made ahead, before the shelves.
    private var steps: [() -> Void] = []
    private var link: CADisplayLink?
    private let bench = UIView()

    /// What a shelf shows now and how wide its line is, `nil` when it is no longer on the page.
    var content: ((Discover.ShelfKind) -> (content: DiscoverShelfView.Content, width: CGFloat)?)?
    weak var delegate: DiscoverShelfDelegate? {
        didSet { for shelf in shelves.values { shelf.delegate = delegate } }
    }

    /// Puts the bench on a page, over its left edge where nothing of it shows and still drawn with the rest.
    func work(on page: UIView) {
        bench.isUserInteractionEnabled = false
        bench.accessibilityElementsHidden = true
        page.insertSubview(bench, at: 0)
    }

    func shelf(_ kind: Discover.ShelfKind) -> DiscoverShelfView {
        if let made = shelves[kind] { return made }
        let fresh = DiscoverShelfView()
        fresh.delegate = delegate
        shelves[kind] = fresh
        return fresh
    }

    /// Has these done first, each in a frame of its own.
    func prepare(_ steps: [() -> Void]) {
        self.steps = steps
    }

    /// Lays out something else of the page where nobody sees it, until its place takes it.
    func lay(_ block: UIView) {
        bench.addSubview(block)
        block.layoutIfNeeded()
    }

    /// Has these shelves made, or shown what is new, in this order and lets go of all others.
    func make(_ kinds: [Discover.ShelfKind]) {
        for kind in shelves.keys where !kinds.contains(kind) { shelves.removeValue(forKey: kind)?.leave(bench) }
        waiting = kinds
        guard link == nil, !kinds.isEmpty || !steps.isEmpty else { return }
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = MidgarFrameRate.follow.range()
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    /// Lets go of the shelves that are not on screen, when the system asks for memory.
    func letGo() {
        stop()
        (waiting, steps) = ([], [])
        for (kind, shelf) in shelves where shelf.superview == nil || shelf.superview === bench {
            shelf.leave(bench)
            shelves[kind] = nil
        }
    }

    /// Moves every row back to its first cover.
    func rewind() {
        for shelf in shelves.values { shelf.travelled = 0 }
    }

    @objc private func step() {
        if !steps.isEmpty { return steps.removeFirst()() }
        guard let kind = waiting.first else { return stop() }
        guard let (content, width) = content?(kind) else { return waiting.removeFirst(1) }
        let shelf = shelf(kind)
        guard shelf.superview == nil || shelf.superview === bench else {
            shelf.show(content)
            return waiting.removeFirst(1)
        }
        if shelf.superview == nil { bench.addSubview(shelf) }
        bench.frame.origin.x = -2 * width
        if shelf.grow(content, to: width) { waiting.removeFirst(1) }
    }
}

private extension DiscoverShelfView {

    func leave(_ bench: UIView) {
        if superview === bench { removeFromSuperview() }
    }

    /// Makes the shelf wide enough for one more of its covers, and answers whether it is as wide as its line now.
    func grow(_ content: Content, to width: CGFloat) -> Bool {
        let isWhole = bounds.width == width && self.content?.size == content.size
        if isWhole {
            show(content)
            return true
        }
        let one = content.size.cover + content.size.between
        let next = bounds.width < one || self.content?.size != content.size ? content.size.leading + one : bounds.width + one
        frame = CGRect(x: 0, y: 0, width: min(next, width), height: content.size.height)
        show(content)
        layoutIfNeeded()
        return bounds.width == width
    }
}

/// The place of a shelf on Discover's page, which holds whichever shelf stands there.
final class DiscoverShelfPlace: UICollectionViewCell {

    static let reuseID = "DiscoverShelfPlace"
    private(set) weak var shelf: DiscoverShelfView?

    /// Holds `shelf`. Shelves that share a line each keep to their lane of it.
    func hold(_ shelf: DiscoverShelfView, isShared: Bool) {
        contentView.clipsToBounds = isShared
        guard shelf.superview !== contentView else { return setNeedsLayout() }
        contentView.subviews.forEach { $0.removeFromSuperview() }
        self.shelf = shelf
        contentView.addSubview(shelf)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let shelf, shelf.superview === contentView, let size = shelf.content?.size else { return }
        let frame = CGRect(x: 0, y: 0, width: contentView.bounds.width, height: size.height)
        if shelf.frame != frame { shelf.frame = frame }
    }
}
