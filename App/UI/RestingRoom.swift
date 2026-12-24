import UIKit

/// The room a page has between its bars while they stand at full height. The tab bar folds away and a search field leaves
/// as a page scrolls, so a page that took its layout from the room of the moment would change under the finger.
nonisolated struct RestingRoom {

    private var page = CGSize.zero
    private var insets = UIEdgeInsets.zero

    /// The room in a page of this size whose bars cover `insets` now: what the tallest bars since it got its size leave.
    mutating func room(in page: CGSize, under insets: UIEdgeInsets) -> CGSize {
        if page != self.page {
            self.page = page
            self.insets = .zero
        }
        self.insets.top = max(self.insets.top, insets.top)
        self.insets.bottom = max(self.insets.bottom, insets.bottom)
        return CGSize(
            width: page.width - insets.left - insets.right,
            height: page.height - self.insets.top - self.insets.bottom
        )
    }

    @MainActor mutating func room(of view: UIView) -> CGSize {
        room(in: view.bounds.size, under: view.safeAreaInsets)
    }
}
