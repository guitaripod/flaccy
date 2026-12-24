import UIKit

/// A hardware keyboard's place in a list: the arrow keys walk the rows a
/// finger could open, Return opens the one under them, and that row wears a
/// quiet ring and stays on screen. Selecting by touch stays the list's own.
final class ListKeyboardFocus {

    private enum Rows {
        case collection(UICollectionView)
        case table(UITableView)
    }

    private let rows: Rows
    private let ring: KeyboardFocusRing
    private let skipping: (IndexPath) -> Bool
    private let feedback = UISelectionFeedbackGenerator()
    private var path: IndexPath?
    private var observations: [NSKeyValueObservation] = []

    init(collectionView: UICollectionView, cornerRadius: CGFloat = 12) {
        rows = .collection(collectionView)
        ring = KeyboardFocusRing(cornerRadius: cornerRadius)
        skipping = { _ in false }
        collectionView.addSubview(ring)
        observe(collectionView)
    }

    init(tableView: UITableView, cornerRadius: CGFloat = 12, skipping: @escaping (IndexPath) -> Bool = { _ in false }) {
        rows = .table(tableView)
        ring = KeyboardFocusRing(cornerRadius: cornerRadius)
        self.skipping = skipping
        tableView.addSubview(ring)
        observe(tableView)
    }

    /// The keys a list answers. They carry no modifier, so a text field keeps
    /// the arrows and Return while one is being edited.
    static func keyCommands(action: Selector) -> [UIKeyCommand] {
        let sideways = UIKeyCommand.sidewaysArrows(in: UIApplication.shared.userInterfaceLayoutDirection)
        return [
            UIKeyCommand(title: String(localized: "Move Up"), action: action, input: UIKeyCommand.inputUpArrow, modifierFlags: []),
            UIKeyCommand(title: String(localized: "Move Down"), action: action, input: UIKeyCommand.inputDownArrow, modifierFlags: []),
            UIKeyCommand(title: String(localized: "Previous Item"), action: action, input: sideways.back, modifierFlags: []),
            UIKeyCommand(title: String(localized: "Next Item"), action: action, input: sideways.onward, modifierFlags: []),
            UIKeyCommand(title: String(localized: "Open"), action: action, input: "\r", modifierFlags: []),
        ]
    }

    func handle(_ command: UIKeyCommand) {
        let sideways = UIKeyCommand.sidewaysArrows(in: scrollView.effectiveUserInterfaceLayoutDirection)
        switch command.input {
        case UIKeyCommand.inputUpArrow: move(by: -1, vertically: true)
        case UIKeyCommand.inputDownArrow: move(by: 1, vertically: true)
        case sideways.back: move(by: -1, vertically: false)
        case sideways.onward: move(by: 1, vertically: false)
        case "\r": open()
        default: break
        }
    }

    /// Drops the ring and forgets the row, for a list that has become another
    /// list: a new segment, a new search, a new queue.
    func clear() {
        path = nil
        ring.isHidden = true
    }

    /// Puts the ring back where the keyboard left it after the list laid out
    /// again, and hides it when that row is gone.
    func refresh() {
        placeRing()
    }

    /// Opens the row under the keys the way a tap would, while that row is
    /// still the one on screen.
    func open() {
        guard let path, let frame = frame(of: path), isIncluded(path) else { return }
        let visible = scrollView.bounds.inset(by: scrollView.adjustedContentInset)
        guard visible.intersects(frame) else { return }
        switch rows {
        case .collection(let list):
            list.delegate?.collectionView?(list, didSelectItemAt: path)
        case .table(let list):
            list.delegate?.tableView?(list, didSelectRowAt: path)
        }
    }

    private func move(by delta: Int, vertically: Bool) {
        guard let current = path, isPresent(current) else {
            if let start = startPath(forward: delta > 0) { focus(start) }
            return
        }
        let step = vertically ? max(rowLength(at: current), 1) : 1
        guard var target = offset(current, by: delta * step) else { return }
        var hops = 0
        while !isIncluded(target) {
            guard let next = offset(target, by: delta), hops < 200 else { return }
            target = next
            hops += 1
        }
        focus(target)
    }

    private func focus(_ path: IndexPath) {
        self.path = path
        reveal(path)
        placeRing()
        feedback.selectionChanged()
    }

    private func reveal(_ path: IndexPath) {
        guard let frame = frame(of: path) else { return }
        let list = scrollView
        let visible = list.bounds.inset(by: list.adjustedContentInset)
        guard !visible.contains(frame) else { return }
        switch rows {
        case .collection(let collectionView):
            collectionView.scrollToItem(at: path, at: .centeredVertically, animated: true)
        case .table(let tableView):
            tableView.scrollToRow(at: path, at: .middle, animated: true)
        }
    }

    private func placeRing() {
        guard let path,
              let frame = frame(of: path) else {
            ring.isHidden = true
            return
        }
        let list = scrollView
        ring.tintColor = list.tintColor
        ring.applyAppearance()
        ring.frame = frame.insetBy(dx: 2, dy: 1)
        list.bringSubviewToFront(ring)
        ring.isHidden = false
    }

    private func frame(of path: IndexPath) -> CGRect? {
        switch rows {
        case .collection(let list):
            guard path.section < list.numberOfSections,
                  path.item < list.numberOfItems(inSection: path.section) else { return nil }
            return list.layoutAttributesForItem(at: path)?.frame
        case .table(let list):
            guard path.section < list.numberOfSections,
                  path.row < list.numberOfRows(inSection: path.section) else { return nil }
            return list.rectForRow(at: path)
        }
    }

    /// How many rows share the focused row's line: one in a plain list, the
    /// cover count in a grid, so Down moves a whole row rather than one tile.
    private func rowLength(at path: IndexPath) -> Int {
        guard case .collection(let list) = rows,
              let frame = list.layoutAttributesForItem(at: path)?.frame else { return 1 }
        var length = 1
        var item = path.item + 1
        while item < list.numberOfItems(inSection: path.section),
              let next = list.layoutAttributesForItem(at: IndexPath(item: item, section: path.section)),
              abs(next.frame.minY - frame.minY) < 1,
              length < 12 {
            length += 1
            item += 1
        }
        return length
    }

    private func offset(_ path: IndexPath, by steps: Int) -> IndexPath? {
        var path = path
        var remaining = abs(steps)
        let forward = steps > 0
        while remaining > 0 {
            guard let next = adjacent(path, forward: forward) else { return nil }
            path = next
            remaining -= 1
        }
        return path
    }

    private func adjacent(_ path: IndexPath, forward: Bool) -> IndexPath? {
        if forward {
            if path.item + 1 < numberOfItems(inSection: path.section) {
                return IndexPath(item: path.item + 1, section: path.section)
            }
            var section = path.section + 1
            while section < numberOfSections {
                if numberOfItems(inSection: section) > 0 { return IndexPath(item: 0, section: section) }
                section += 1
            }
            return nil
        } else {
            if path.item > 0 { return IndexPath(item: path.item - 1, section: path.section) }
            var section = path.section - 1
            while section >= 0 {
                let count = numberOfItems(inSection: section)
                if count > 0 { return IndexPath(item: count - 1, section: section) }
                section -= 1
            }
            return nil
        }
    }

    private func startPath(forward: Bool) -> IndexPath? {
        let visible = visiblePaths().filter(isIncluded)
        if forward, let first = visible.first { return first }
        if !forward, let last = visible.last { return last }
        let sections = forward ? Array(0..<numberOfSections) : Array((0..<numberOfSections).reversed())
        for section in sections {
            let count = numberOfItems(inSection: section)
            let items = forward ? Array(0..<count) : Array((0..<count).reversed())
            for item in items where isIncluded(IndexPath(item: item, section: section)) {
                return IndexPath(item: item, section: section)
            }
        }
        return nil
    }

    private func visiblePaths() -> [IndexPath] {
        let paths: [IndexPath]
        switch rows {
        case .collection(let list): paths = list.indexPathsForVisibleItems
        case .table(let list): paths = list.indexPathsForVisibleRows ?? []
        }
        return paths.sorted { ($0.section, $0.item) < ($1.section, $1.item) }
    }

    private func isIncluded(_ path: IndexPath) -> Bool {
        guard !skipping(path) else { return false }
        guard case .collection(let list) = rows else { return true }
        return list.delegate?.collectionView?(list, shouldSelectItemAt: path) ?? true
    }

    /// Whether the row the keys are on is still in the list, after a reload
    /// took away its section or its song.
    private func isPresent(_ path: IndexPath) -> Bool {
        path.section < numberOfSections && path.item < numberOfItems(inSection: path.section)
    }

    private var numberOfSections: Int {
        switch rows {
        case .collection(let list): list.numberOfSections
        case .table(let list): list.numberOfSections
        }
    }

    private func numberOfItems(inSection section: Int) -> Int {
        switch rows {
        case .collection(let list): list.numberOfItems(inSection: section)
        case .table(let list): list.numberOfRows(inSection: section)
        }
    }

    private var scrollView: UIScrollView {
        switch rows {
        case .collection(let list): list
        case .table(let list): list
        }
    }

    private func observe(_ list: UIScrollView) {
        observations = [
            list.observe(\.contentOffset) { [weak self] _, _ in MainActor.assumeIsolated { self?.placeRing() } },
            list.observe(\.contentSize) { [weak self] _, _ in MainActor.assumeIsolated { self?.placeRing() } },
            list.observe(\.bounds) { [weak self] _, _ in MainActor.assumeIsolated { self?.placeRing() } },
        ]
    }
}

/// The two-point ring around the row the keyboard is on: the pointer's own
/// highlight is the system's, and this is the only mark a key press leaves.
private final class KeyboardFocusRing: UIView {

    init(cornerRadius: CGFloat) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        isHidden = true
        layer.borderWidth = 2
        layer.cornerCurve = .continuous
        layer.cornerRadius = cornerRadius
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func applyAppearance() {
        layer.borderColor = tintColor.resolvedColor(with: traitCollection).cgColor
    }
}
