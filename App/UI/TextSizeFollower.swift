import UIKit

/// Measures what a page has measured itself again once the reader has changed the text size, which Control Center does over
/// an open app. Labels grow by themselves. A button whose words have their font from a transformer or an attribute draws
/// them larger too, but keeps the width it had and cuts them; the header of a list and a sheet keep their height.
final class TextSizeFollower {

    static let shared = TextSizeFollower()

    func start() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(textSizeChanged), name: UIContentSizeCategory.didChangeNotification, object: nil
        )
    }

    /// The new size reaches the views after its notice does, so they are measured one turn of the run loop later.
    @objc private func textSizeChanged() {
        DispatchQueue.main.async { Self.measureAgain() }
    }

    private static func measureAgain() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                window.measureButtonsAgain()
                window.rootViewController?.measureAgain()
            }
        }
    }
}

extension UIView {

    /// Bars look after their own buttons. A row or a heading that holds a button has its list measure it again too, or it
    /// keeps its height and squeezes the words above the button. Answers whether there was a button.
    @discardableResult
    func measureButtonsAgain() -> Bool {
        guard !(self is UINavigationBar), !(self is UITabBar) else { return false }
        var holdsButton = false
        if let button = self as? UIButton, button.configuration != nil {
            button.setNeedsUpdateConfiguration()
            button.invalidateIntrinsicContentSize()
            holdsButton = true
        }
        for view in subviews where view.measureButtonsAgain() { holdsButton = true }
        if holdsButton, isMeasuredByAList { invalidateIntrinsicContentSize() }
        return holdsButton
    }

    private var isMeasuredByAList: Bool {
        self is UICollectionReusableView || self is UITableViewCell || self is UITableViewHeaderFooterView
    }
}

private extension UIViewController {

    /// Gives this page and every one it holds a layout pass, in which they fit the headers of their lists, and has a sheet
    /// settle its height again. The pages under the one in sight and those of the other tabs stand in no window, so their
    /// buttons are measured here.
    func measureAgain() {
        if let view = viewIfLoaded {
            if view.window == nil { view.measureButtonsAgain() }
            view.setNeedsLayout()
        }
        children.forEach { $0.measureAgain() }
        if let presentedViewController, presentedViewController.presentingViewController === self {
            presentedViewController.measureAgain()
            presentedViewController.sheetPresentationController?.invalidateDetents()
        }
    }
}
