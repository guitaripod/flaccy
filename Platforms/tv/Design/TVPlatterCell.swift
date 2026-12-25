import UIKit

/// A row on a platter that turns white under the focus, the way the Apple TV's own lists do. Subclasses put their views in
/// `platter` and colour them in `paint(focused:)`.
class TVPlatterCell: UICollectionViewCell {

    let platter = UIView()
    var restingColor: UIColor { .clear }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        contentView.clipsToBounds = false
        platter.layer.cornerRadius = 18
        platter.layer.cornerCurve = .continuous
        platter.layer.shadowColor = UIColor.black.cgColor
        platter.layer.shadowOffset = CGSize(width: 0, height: 12)
        platter.layer.shadowRadius = 22
        contentView.addSubview(platter)
        platter.pin(to: contentView)
        isAccessibilityElement = true
        accessibilityTraits = .button
        repaint()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func paint(focused: Bool) {}

    private var standsInFocused = false

    /// Draws the row as focused for a control that holds it and has the focus itself.
    final func standIn(focused: Bool) {
        standsInFocused = focused
        repaint()
    }

    final func repaint() {
        let focused = isFocused || standsInFocused
        platter.backgroundColor = focused ? TVColor.focused : restingColor
        platter.layer.shadowOpacity = focused ? 0.4 : 0
        platter.transform = focused ? CGAffineTransform(scaleX: 1.02, y: 1.02) : .identity
        paint(focused: focused)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        coordinator.addCoordinatedAnimations { self.repaint() }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.type == .select }) {
            UIView.animate(withDuration: 0.1) { self.platter.transform = .identity }
        }
        super.pressesBegan(presses, with: event)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        UIView.animate(withDuration: 0.15) { self.repaint() }
        super.pressesEnded(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        UIView.animate(withDuration: 0.15) { self.repaint() }
        super.pressesCancelled(presses, with: event)
    }
}

/// A line of a list that leads somewhere: a symbol, a title, a line under it, and what stands at its end.
final class TVOptionCell: TVPlatterCell {

    static let reuseID = "option"

    nonisolated struct Content: Hashable, Sendable {
        var symbol: String
        var title: String
        var detail: String?
        /// What the row is set to, at its end.
        var value: String?
        var isChosen = false
        var isBusy = false
        var leadsOn = true
    }

    private let icon = UIImageView()
    private let titleLabel = UILabel.tv(font: TVFont.bodyBold)
    private let detailLabel = UILabel.tv(font: TVFont.small, color: TVColor.secondInk, lines: 2)
    private let valueLabel = UILabel.tv(font: TVFont.body, color: TVColor.secondInk, alignment: .trailing)
    private let end = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)

    override var restingColor: UIColor { TVColor.platter }

    override init(frame: CGRect) {
        super.init(frame: frame)
        icon.contentMode = .center
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 34, weight: .medium)
        end.contentMode = .center
        end.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold)
        for view in [valueLabel, end, spinner] {
            view.setContentHuggingPriority(.required, for: .horizontal)
            view.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        let words = UIStackView.tv(.vertical, spacing: 4, [titleLabel, detailLabel])
        let row = UIStackView.tv(.horizontal, spacing: 28, alignment: .center, [icon, words, spinner, valueLabel, end])
        platter.addSubview(row)
        row.pin(to: platter, insets: NSDirectionalEdgeInsets(top: 18, leading: 34, bottom: 18, trailing: 34))
        icon.widthAnchor.constraint(equalToConstant: 56).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ content: Content) {
        UIView.performWithoutAnimation {
            fill(with: content)
            layoutIfNeeded()
        }
    }

    /// Lists fill their rows inside an animation of their own, where a stack that hides a view and shows it again can leave
    /// it standing, so this runs outside of one.
    private func fill(with content: Content) {
        icon.image = UIImage(systemName: content.symbol)
        titleLabel.text = content.title
        detailLabel.text = content.detail
        detailLabel.isHidden = content.detail?.isEmpty ?? true
        valueLabel.text = content.value
        valueLabel.isHidden = content.value == nil
        end.image = content.isChosen ? UIImage(systemName: "checkmark") : content.leadsOn ? UIImage(systemName: "chevron.forward") : nil
        end.isHidden = end.image == nil || content.isBusy
        if content.isBusy { spinner.startAnimating() } else { spinner.stopAnimating() }
        accessibilityLabel = [content.title, content.detail].compactMap { $0 }.joined(separator: ", ")
        accessibilityValue = content.value
        accessibilityTraits = content.isChosen ? [.button, .selected] : .button
        repaint()
    }

    override func paint(focused: Bool) {
        icon.tintColor = focused ? TVColor.focusedInk : TVColor.accent
        titleLabel.textColor = focused ? TVColor.focusedInk : TVColor.ink
        detailLabel.textColor = focused ? TVColor.focusedSecondInk : TVColor.secondInk
        valueLabel.textColor = detailLabel.textColor
        end.tintColor = focused ? TVColor.focusedSecondInk : TVColor.secondInk
        spinner.color = focused ? TVColor.focusedInk : TVColor.ink
    }
}
