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
#else
extension NSView {

    /// Turns the bars this layer-backed view lays out from the left over in a language read from the right, so that they
    /// fill from the end their row begins at.
    func fillFromTheLeadingEdge() {
        guard userInterfaceLayoutDirection == .rightToLeft else { return }
        layer?.sublayerTransform = CATransform3DMakeScale(-1, 1, 1)
    }
}
#endif
