#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

extension NSTextAlignment {

    /// The far end of a line in the app's language: the right, and in Arabic the left. The system names only the near
    /// end, `.natural`; with `.right` a value whose label is wider than its words stands beside its caption in Arabic
    /// instead of at the end of the row.
    @MainActor static var trailing: NSTextAlignment {
        #if canImport(UIKit)
        let direction = UIApplication.shared.userInterfaceLayoutDirection
        #else
        let direction = NSApplication.shared.userInterfaceLayoutDirection
        #endif
        return direction == .rightToLeft ? .left : .right
    }
}

#if canImport(UIKit)
extension UIView {

    /// Turns the bars this view lays out from the left over in a language read from the right, so that they fill from the
    /// end their row begins at, as a `UIProgressView` does by itself.
    func fillFromTheLeadingEdge() {
        guard effectiveUserInterfaceLayoutDirection == .rightToLeft else { return }
        layer.sublayerTransform = CATransform3DMakeScale(-1, 1, 1)
    }
}

extension UIKeyCommand {

    /// The arrow keys that go back and onward along a line of covers. A grid begins at the right in a language read from
    /// there, and with the left key always going back the ring moved away from where the key points.
    static func sidewaysArrows(in direction: UIUserInterfaceLayoutDirection) -> (back: String, onward: String) {
        direction == .rightToLeft ? (inputRightArrow, inputLeftArrow) : (inputLeftArrow, inputRightArrow)
    }
}
#else
extension NSView {

    /// Turns the bars this layer-backed view lays out from the left over in a language read from the right, so that they
    /// fill from the end their row begins at.
    func fillFromTheLeadingEdge() {
        guard userInterfaceLayoutDirection == .rightToLeft else { return }
        layer?.sublayerTransform = CATransform3DMakeScale(-1, 1, 1)
    }
}

extension NSTextField {

    /// Starts what is typed at the end its language is read from. AppKit begins a field made in code at the left
    /// whatever the language, so in Arabic a name stood at the far end of its field, away from its label.
    func writeFromTheLeadingEdge() {
        alignment = .natural
    }

    /// The one line an alert asks for: a name, or a sentence.
    static func entry(width: CGFloat) -> NSTextField {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: width, height: 24))
        field.writeFromTheLeadingEdge()
        return field
    }
}
#endif
