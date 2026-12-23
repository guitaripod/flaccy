import UIKit

extension UIView {

    /// Keeps an icon, a mark or a number beside a text at its own width. Hugging alone does not: a label and an image
    /// resist being squeezed with the same priority, so a line a little too long for the row takes its room from the icon
    /// and still ends up cut.
    func keepOwnWidth() {
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }
}

extension UILayoutPriority {

    /// For the width a page or a column should fill. A label resists being squeezed at `.defaultHigh`, so a width asked
    /// for at that same priority is a tie: the page grows past the edge of the screen and its headline loses a line.
    static let almostRequired = UILayoutPriority(999)
}
