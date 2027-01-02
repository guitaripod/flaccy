import UIKit

extension UILabel {

    /// Keeps the label to `usual` lines at the usual text sizes and lets it go on to `large` of them at the accessibility
    /// sizes, where a line of a narrow column holds a few letters.
    func setLines(_ usual: Int = 1, large: Int = 2) {
        fitLines(usual, large)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (label: UILabel, _) in label.fitLines(usual, large) }
    }

    private func fitLines(_ usual: Int, _ large: Int) {
        numberOfLines = traitCollection.lines(usual, large: large)
    }
}

extension UITraitCollection {

    /// How many lines a label set by `setLines` takes for a reader with these traits.
    func lines(_ usual: Int = 1, large: Int = 2) -> Int {
        preferredContentSizeCategory.isAccessibilityCategory ? large : usual
    }
}

extension UIStackView {

    /// Moves a view into the stack from wherever it stands, to `index` or to the end. Without this, one that stands in a
    /// stack inside this one is listed by both and stays where it is.
    func takeIn(_ view: UIView, at index: Int? = nil) {
        view.removeFromSuperview()
        insertArrangedSubview(view, at: index ?? arrangedSubviews.count)
    }

    /// Keeps the views on one line, `gap` apart, at the usual text sizes and below one another at the accessibility sizes.
    func standByTextSize(apart gap: CGFloat) {
        fitTextSize(gap)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (row: UIStackView, _) in row.fitTextSize(gap) }
    }

    private func fitTextSize(_ gap: CGFloat) {
        stand(sideBySide: !traitCollection.preferredContentSizeCategory.isAccessibilityCategory, apart: gap)
    }
}

extension UIButton {

    /// Keeps the symbol beside the button's words in their size when the reader changes the text size, which the words
    /// follow by themselves. A cell that sets its button up anew each time has no use for it.
    func keepSymbolInStep(_ style: UIFont.TextStyle, size: CGFloat, weight: UIFont.Weight, maxSize: CGFloat) {
        fitSymbol(style, size, weight, maxSize)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (button: UIButton, _) in
            button.fitSymbol(style, size, weight, maxSize)
        }
    }

    private func fitSymbol(_ style: UIFont.TextStyle, _ size: CGFloat, _ weight: UIFont.Weight, _ maxSize: CGFloat) {
        configuration?.preferredSymbolConfigurationForImage = .scaled(
            style, size: size, weight: weight.symbolWeight(), maxSize: maxSize, compatibleWith: traitCollection
        )
    }
}

extension UIImageView {

    /// Shows its symbol as large as words of this font, which stop growing at `maxSize`, now and after each change of the
    /// reader's text size.
    func keepSymbolInStep(_ style: UIFont.TextStyle, size: CGFloat, weight: UIImage.SymbolWeight, maxSize: CGFloat) {
        fitSymbol(style, size, weight, maxSize)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: UIImageView, _) in
            view.fitSymbol(style, size, weight, maxSize)
        }
    }

    private func fitSymbol(_ style: UIFont.TextStyle, _ size: CGFloat, _ weight: UIImage.SymbolWeight, _ maxSize: CGFloat) {
        preferredSymbolConfiguration = .scaled(
            style, size: size, weight: weight, maxSize: maxSize, compatibleWith: traitCollection
        )
    }

    /// Takes the size its page gives it, whatever picture it holds. A picture asks for its own size as firmly as a label
    /// for its words, so a large one squeezes the words beside it, or its frame grows once it has loaded.
    func leaveSizeToPage() {
        for axis in [NSLayoutConstraint.Axis.horizontal, .vertical] {
            setContentCompressionResistancePriority(.fittingSizeLevel, for: axis)
            setContentHuggingPriority(.fittingSizeLevel, for: axis)
        }
    }
}

extension UIButton.Configuration {

    /// Stands a button's words flush with the text around it, `vertical` points from its top and bottom. A button cuts
    /// its title to its own rounded shape, which took the corners off the first and last letters here, so this one is
    /// square.
    mutating func sitFlush(vertical: CGFloat = 0) {
        contentInsets = NSDirectionalEdgeInsets(top: vertical, leading: 0, bottom: vertical, trailing: 0)
        cornerStyle = .fixed
        background.cornerRadius = 0
    }

    /// Sets a button's words, and the symbol beside them, in one size that grows with the reader's text size as far as
    /// `maxSize`; `symbol` is the symbol's size where it is smaller than the words. Left to itself the symbol goes on
    /// growing beside words that have stopped. A button whose title brings its font as an attribute keeps the width it
    /// had when the text size changes, and cuts the title.
    mutating func setWords(
        _ style: UIFont.TextStyle, size: CGFloat, weight: UIFont.Weight, maxSize: CGFloat = .greatestFiniteMagnitude,
        symbol: CGFloat? = nil, color: UIColor? = nil
    ) {
        titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.scaled(style, size: size, weight: weight, maxSize: maxSize)
            if let color { attributes.foregroundColor = color }
            return attributes
        }
        let symbol = symbol ?? size
        preferredSymbolConfigurationForImage = .scaled(
            style, size: symbol, weight: weight.symbolWeight(), maxSize: maxSize / size * symbol
        )
    }
}

extension UISheetPresentationController {

    /// Lets a sheet open over half the screen and be pulled up. At the accessibility text sizes it only stands whole, since
    /// half a small phone holds its title and little else there, and so it does on a phone held sideways, where it keeps to the
    /// bottom edge and is swiped away as it is upright; an open sheet follows once its detents are asked again.
    func opensAtHalf() {
        let half = Detent.custom(identifier: .init("half")) { context in
            let readsLarge = UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory
            let isLow = context.containerTraitCollection.verticalSizeClass == .compact
            return readsLarge || isLow ? nil : Detent.medium().resolvedValue(in: context)
        }
        detents = [half, .large()]
        prefersEdgeAttachedInCompactHeight = true
    }
}
