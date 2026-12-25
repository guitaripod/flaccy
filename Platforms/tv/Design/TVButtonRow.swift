import UIKit

/// Buttons side by side, the first of them the one to press. A row that comes to say something else keeps its buttons, so the
/// focus stays where the person left it.
final class TVButtonRow: UIStackView {

    /// How wide the row may be. Whoever holds it says so, once it is laid out where that depends on the window.
    var room: CGFloat {
        didSet { if room != oldValue { fit() } }
    }

    private let roomySpacing: CGFloat
    private var actions: [TVStatusView.Action] = []

    var first: TVButton? { arrangedSubviews.first as? TVButton }

    init(spacing: CGFloat, room: CGFloat = .greatestFiniteMagnitude, _ buttons: [TVButton] = []) {
        self.room = room
        roomySpacing = spacing
        super.init(frame: .zero)
        axis = .horizontal
        alignment = .center
        self.spacing = spacing
        buttons.forEach(addArrangedSubview)
        fit()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ actions: [TVStatusView.Action]) {
        self.actions = actions
        arrangedSubviews.dropFirst(actions.count).forEach { $0.removeFromSuperview() }
        for (index, action) in actions.enumerated() {
            guard index < arrangedSubviews.count else {
                addArrangedSubview(button(at: index, action))
                continue
            }
            (arrangedSubviews[index] as? TVButton)?.set(action.title, symbol: action.symbol)
        }
        fit()
    }

    /// Draws the buttons in and together when their labels would otherwise be cut, as in the languages with the longest words.
    private func fit() {
        let buttons = arrangedSubviews.compactMap { $0 as? TVButton }
        buttons.forEach { $0.isTight = false }
        let width = buttons.reduce(0) { $0 + $1.intrinsicContentSize.width } + roomySpacing * CGFloat(max(buttons.count - 1, 0))
        let isTight = width > room
        buttons.forEach { $0.isTight = isTight }
        spacing = isTight ? 20 : roomySpacing
    }

    private func button(at index: Int, _ action: TVStatusView.Action) -> TVButton {
        let button = TVButton(action.title, symbol: action.symbol, style: index == 0 ? .prominent : .standard) { [weak self] in
            guard let self, self.actions.indices.contains(index) else { return }
            self.actions[index].run()
        }
        button.setContentHuggingPriority(.required, for: .horizontal)
        return button
    }
}
