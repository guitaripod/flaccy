import UIKit

/// Buttons side by side, the first of them the one to press. A row that comes to say something else keeps its buttons, so the
/// focus stays where the person left it.
final class TVButtonRow: UIStackView {

    private var actions: [TVStatusView.Action] = []

    var first: TVButton? { arrangedSubviews.first as? TVButton }

    init(spacing: CGFloat) {
        super.init(frame: .zero)
        axis = .horizontal
        alignment = .center
        self.spacing = spacing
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
