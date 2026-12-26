import MidgarCore
import UIKit

/// Carries one song of Up Next to another place under the finger that took its grip: the row lifts off the list at
/// once, the others make room with a tick each time it passes one, and the list scrolls under it near the edges. It
/// does what a table's own reordering does, which would put the table in editing mode, where no row can be swiped.
@MainActor
final class QueueRowCarrier: NSObject {

    private let tableView: UITableView
    private let section: Int
    private let stage: UIView
    private var lifted: UIView?
    private var start = 0
    private(set) var place = 0
    private var grabOffset: CGFloat = 0
    private var fingerY: CGFloat = 0
    private var scroller: CADisplayLink?
    private var lastScroll: CFTimeInterval = 0
    private let ticks = UISelectionFeedbackGenerator()
    private static let edge: CGFloat = 76
    private static let fastestScroll: CGFloat = 900

    /// Called once a carried song has been let go somewhere else in the list.
    var onDrop: ((_ from: Int, _ to: Int) -> Void)?
    /// How much of the list's foot something stands over, which counts as its edge.
    var coveredFoot: CGFloat = 0

    init(tableView: UITableView, section: Int, stage: UIView) {
        self.tableView = tableView
        self.section = section
        self.stage = stage
    }

    var isCarrying: Bool { lifted != nil }

    func isCarrying(_ indexPath: IndexPath) -> Bool {
        isCarrying && indexPath.section == section && indexPath.row == place
    }

    /// The song a row shows while one is carried: its own, or the neighbour's that made room.
    func source(of row: Int) -> Int {
        guard isCarrying else { return row }
        return Self.source(of: row, carrying: start, to: place)
    }

    nonisolated static func source(of row: Int, carrying start: Int, to place: Int) -> Int {
        if row == place { return start }
        if row >= start, row < place { return row + 1 }
        if row > place, row <= start { return row - 1 }
        return row
    }

    func handle(_ press: UILongPressGestureRecognizer, in cell: UITableViewCell) {
        fingerY = press.location(in: stage).y
        switch press.state {
        case .began: lift(cell)
        case .changed: carry()
        case .ended: drop(keeps: true)
        case .cancelled, .failed: drop(keeps: false)
        default: break
        }
    }

    /// Puts the row back down at once where it came from, for a queue that changed under it.
    func letGo() {
        guard isCarrying else { return }
        endCarrying()
    }

    private func lift(_ cell: UITableViewCell) {
        guard !isCarrying, let row = tableView.indexPath(for: cell), row.section == section,
              let picture = cell.contentView.snapshotView(afterScreenUpdates: false) else { return }
        ticks.prepare()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        start = row.row
        place = row.row
        let frame = tableView.convert(tableView.rectForRow(at: row), to: stage)
        let plate = UIView(frame: frame)
        plate.backgroundColor = UIColor(white: 0.16, alpha: 0.96)
        plate.layer.cornerRadius = 16
        plate.layer.cornerCurve = .continuous
        plate.layer.shadowOpacity = 0.4
        plate.layer.shadowRadius = 18
        plate.layer.shadowOffset = CGSize(width: 0, height: 8)
        plate.layer.shadowPath = UIBezierPath(roundedRect: plate.bounds, cornerRadius: 16).cgPath
        picture.frame = plate.bounds
        plate.addSubview(picture)
        stage.addSubview(plate)
        grabOffset = fingerY - frame.midY
        lifted = plate
        cell.isHidden = true
        UIView.animate(springDuration: 0.25, bounce: 0.2, initialSpringVelocity: 0, delay: 0, options: [.allowUserInteraction]) {
            plate.transform = CGAffineTransform(scaleX: 1.02, y: 1.02)
        }
        let link = CADisplayLink(target: self, selector: #selector(scrollNearEdges(_:)))
        link.preferredFrameRateRange = MidgarFrameRate.motion.range(on: stage)
        link.add(to: .main, forMode: .common)
        lastScroll = 0
        scroller = link
    }

    private func carry() {
        guard let lifted else { return }
        lifted.center.y = fingerY - grabOffset
        makeRoom(under: lifted.center.y)
    }

    private func makeRoom(under y: CGFloat) {
        let last = tableView.numberOfRows(inSection: section) - 1
        guard last > 0 else { return }
        let point = CGPoint(x: tableView.bounds.midX, y: stage.convert(CGPoint(x: 0, y: y), to: tableView).y)
        let target: Int
        if let over = tableView.indexPathForRow(at: point) {
            target = over.section == section ? over.row : 0
        } else {
            target = point.y <= tableView.rect(forSection: section).minY + 1 ? 0
                : point.y >= tableView.rectForRow(at: IndexPath(row: last, section: section)).maxY ? last : place
        }
        guard target != place else { return }
        let from = IndexPath(row: place, section: section)
        place = target
        ticks.selectionChanged()
        ticks.prepare()
        moveRow(from: from, to: IndexPath(row: target, section: section))
    }

    /// Moves a row with the list held where it is: left alone, a table scrolls to keep its first row in sight, which
    /// slides every song under a finger that carries that row away.
    private func moveRow(from: IndexPath, to: IndexPath) {
        let offset = tableView.contentOffset
        tableView.moveRow(at: from, to: to)
        tableView.layoutIfNeeded()
        if tableView.contentOffset != offset { tableView.contentOffset = offset }
    }

    @objc private func scrollNearEdges(_ link: CADisplayLink) {
        let delta = lastScroll == 0 ? 0 : min(link.timestamp - lastScroll, 1.0 / 30)
        lastScroll = link.timestamp
        guard let lifted, delta > 0 else { return }
        let foot = stage.bounds.height - coveredFoot
        let above = Self.edge - fingerY, below = fingerY - (foot - Self.edge)
        let push = above > 0 ? -above / Self.edge : below > 0 ? below / Self.edge : 0
        guard push != 0 else { return }
        let top = tableView.rect(forSection: section).minY - tableView.adjustedContentInset.top
        let end = max(tableView.contentSize.height + coveredFoot - tableView.bounds.height, top)
        let wanted = tableView.contentOffset.y + min(max(push, -1), 1) * Self.fastestScroll * CGFloat(delta)
        let next = min(max(wanted, min(top, tableView.contentOffset.y)), max(end, tableView.contentOffset.y))
        guard next != tableView.contentOffset.y else { return }
        tableView.contentOffset.y = next
        makeRoom(under: lifted.center.y)
    }

    private func drop(keeps: Bool) {
        guard let lifted else { return }
        scroller?.invalidate()
        scroller = nil
        if !keeps, place != start {
            let from = IndexPath(row: place, section: section)
            place = start
            moveRow(from: from, to: IndexPath(row: start, section: section))
        }
        let frame = tableView.convert(tableView.rectForRow(at: IndexPath(row: place, section: section)), to: stage)
        UIView.animate(springDuration: 0.28, bounce: 0.1, initialSpringVelocity: 0, delay: 0, options: []) {
            lifted.transform = .identity
            lifted.center = CGPoint(x: frame.midX, y: frame.midY)
            lifted.backgroundColor = .clear
            lifted.layer.shadowOpacity = 0
        } completion: { [weak self] _ in
            guard let self, self.lifted === lifted else { return }
            let from = start, to = place
            endCarrying()
            if from != to {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onDrop?(from, to)
            }
        }
    }

    private func endCarrying() {
        scroller?.invalidate()
        scroller = nil
        lifted?.removeFromSuperview()
        lifted = nil
        for cell in tableView.visibleCells { cell.isHidden = false }
    }
}
