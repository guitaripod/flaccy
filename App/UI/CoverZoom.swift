import UIKit

/// A cell whose cover can grow into the page it opens.
protocol CoverZoomSource: UIView {
    /// The cover as it is on screen now, or the music note standing in for one; nil when the cell has neither.
    var zoomCover: UIView? { get }
}

/// A page that opens out of the cover that was tapped and shrinks back into it.
protocol CoverZoomPage: UIViewController {
    /// The cover on the page the tapped one lands on.
    var zoomLanding: UIView { get }
}

extension UINavigationController {

    /// Pushes a page out of its cover. `cover` is asked again on the way back, since the list may have moved or reloaded
    /// by then. Without a cover to grow from, or with Reduce Motion on, the page slides in as any other does.
    func push(_ page: some CoverZoomPage, from cover: @escaping () -> UIView?) {
        if !UIAccessibility.isReduceMotionEnabled, cover() != nil {
            page.growsOutOf(cover)
        }
        pushViewController(page, animated: true)
    }
}

extension CoverZoomPage {

    fileprivate func growsOutOf(_ cover: @escaping () -> UIView?) {
        let options = UIViewController.Transition.ZoomOptions()
        options.alignmentRectProvider = { context in
            guard let page = context.zoomedViewController as? any CoverZoomPage else { return nil }
            return page.zoomLandingRect
        }
        options.interactiveDismissShouldBegin = { context in
            context.willBegin && abs(context.velocity.dx) > abs(context.velocity.dy)
        }
        preferredTransition = .zoom(options: options) { _ in cover() }
    }

    /// Where the cover sits on the page, once it is laid out and while it is still in view.
    fileprivate var zoomLandingRect: CGRect? {
        view.layoutIfNeeded()
        let rect = zoomLanding.convert(zoomLanding.bounds, to: view)
        return rect.isEmpty || !rect.intersects(view.bounds) ? nil : rect
    }
}

extension UICollectionView {

    /// The cover of the cell at `indexPath`, if that cell is on screen.
    func zoomCover(at indexPath: IndexPath?) -> UIView? {
        guard let indexPath, let source = cellForItem(at: indexPath) as? CoverZoomSource,
              let cover = source.zoomCover, cover.window != nil else { return nil }
        return cover
    }
}

extension UIImageView {

    /// This view while it shows a real cover, not a placeholder symbol.
    var shownCover: UIView? {
        guard let image, !image.isSymbolImage else { return nil }
        return self
    }

    /// Shows a cover that arrived after the view was already on screen: a short dissolve instead of a pop. A view that is
    /// off screen, or Reduce Motion, takes it at once.
    func fadeIn(_ cover: UIImage?) {
        if window != nil, !UIAccessibility.isReduceMotionEnabled {
            let dissolve = CATransition()
            dissolve.type = .fade
            dissolve.duration = 0.2
            dissolve.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(dissolve, forKey: "cover")
        }
        image = cover
    }
}
