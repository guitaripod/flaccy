import AppKit

extension NSStackView {

    /// Keeps the space `edgeInsets` asks for on the sides across the stack: above and below a row, before and after a
    /// column. macOS 27 holds those insets no stronger than the stack hugs its views, so a row on glass, in a card or
    /// in another stack shrinks to the height of its text. Call it once the stack has its views.
    func keepInsetsAcross() {
        for view in arrangedSubviews where view.superview === self {
            NSLayoutConstraint.activate(orientation == .horizontal
                ? [
                    view.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: edgeInsets.top),
                    bottomAnchor.constraint(greaterThanOrEqualTo: view.bottomAnchor, constant: edgeInsets.bottom),
                ]
                : [
                    view.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: edgeInsets.left),
                    trailingAnchor.constraint(greaterThanOrEqualTo: view.trailingAnchor, constant: edgeInsets.right),
                ])
        }
    }
}
