import AppKit

/// The top of the full-window player: the buttons of its panels in the middle, those that act on the song at the end. A window
/// without room for all of them moves the middle aside first. Then the song's buttons drop their words, and at last the panels'.
final class NowPlayingHeaderView: NSView {

    private static let gap: CGFloat = 12
    private static let closeInset: CGFloat = 60

    private let close: NSView
    private let panels: NSStackView
    private let actions: NSStackView

    init(close: NSView, panels: NSStackView, actions: NSStackView) {
        self.close = close
        self.panels = panels
        self.actions = actions
        super.init(frame: .zero)
        for view in [close, panels, actions] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        for capsule in capsules(in: panels) + capsules(in: actions) {
            capsule.onWidthChange = { [weak self] in self?.needsLayout = true }
        }
        NSLayoutConstraint.activate([
            close.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.closeInset),
            close.centerYAnchor.constraint(equalTo: centerYAnchor),
            panels.centerXAnchor.constraint(equalTo: centerXAnchor).with(priority: .defaultLow),
            panels.leadingAnchor.constraint(greaterThanOrEqualTo: close.trailingAnchor, constant: Self.gap),
            panels.topAnchor.constraint(equalTo: topAnchor),
            panels.bottomAnchor.constraint(equalTo: bottomAnchor),
            actions.leadingAnchor.constraint(greaterThanOrEqualTo: panels.trailingAnchor, constant: Self.gap),
            actions.trailingAnchor.constraint(equalTo: trailingAnchor),
            actions.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        shareWidth()
        super.layout()
    }

    private func shareWidth() {
        let room = bounds.width - Self.closeInset - close.fittingSize.width - Self.gap * 2
        guard room > 0 else { return }
        let actionsLoseWords = width(of: panels, compact: false) + width(of: actions, compact: false) > room
        let panelsLoseWords = width(of: panels, compact: false) + width(of: actions, compact: true) > room
        capsules(in: actions).forEach { $0.isCompact = actionsLoseWords }
        capsules(in: panels).forEach { $0.isCompact = panelsLoseWords }
    }

    private func capsules(in row: NSStackView) -> [CapsuleButton] {
        row.arrangedSubviews.compactMap { $0 as? CapsuleButton }
    }

    private func width(of row: NSStackView, compact: Bool) -> CGFloat {
        let shown = row.arrangedSubviews.filter { !$0.isHidden }
        return shown.reduce(row.spacing * CGFloat(max(shown.count - 1, 0))) { width, view in
            guard let capsule = view as? CapsuleButton else { return width + view.fittingSize.width }
            return width + (compact ? capsule.symbolWidth : capsule.fullWidth)
        }
    }
}
