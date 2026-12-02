import UIKit

/// Whether the system draws this screen's bars down a side edge rather than
/// across its top and bottom, which an iPhone Duo does on its outer display and
/// on its inner display held sideways. Read from the traits every time, never
/// from the device: one window gains and loses the bar by folding, turning or
/// sharing the screen, and a screen inside a split view keeps horizontal bars
/// while the window around it takes a vertical one. In that bar the navigation
/// item's buttons stack at the top and the screen's toolbar items dock at the
/// foot, under the thumb.
enum VerticalBar {

    /// The edge the system prefers, which it reports whether or not a vertical
    /// bar is drawn: the inner display held upright and every ordinary iPhone
    /// answer `false`.
    static func isPresent(in traits: UITraitCollection?) -> Bool {
        #if canImport(UIKit, _version: 9127.0.85)
        guard #available(iOS 27.1, *), let traits else { return false }
        return traits.verticalBarEdge == .leading || traits.verticalBarEdge == .trailing
        #else
        return false
        #endif
    }

    /// Calls `changed` on `controller` whenever a trait that can move its bars
    /// changes.
    @MainActor
    static func observe<Controller: UIViewController>(
        _ controller: Controller, _ changed: @escaping @MainActor (Controller) -> Void
    ) {
        #if canImport(UIKit, _version: 9127.0.85)
        guard #available(iOS 27.1, *) else { return }
        controller.registerForTraitChanges(UITraitCollection.systemTraitsAffectingVerticalBarEdge) {
            (observed: Controller, _: UITraitCollection) in
            MainActor.assumeIsolated { changed(observed) }
        }
        #endif
    }

    /// Asks an item to stay in the bar ahead of its neighbours when the bar runs
    /// short — on the outer display held sideways, above the keyboard or in a
    /// Split View half — or to be the first to leave for the overflow menu.
    @MainActor
    static func rank(_ item: UIBarButtonItem, _ rank: Rank) {
        #if canImport(UIKit, _version: 9127.0.85)
        guard #available(iOS 27.0, *) else { return }
        switch rank {
        case .keep: item.visibilityPriority = .high
        case .standard: item.visibilityPriority = .standard
        case .first: item.visibilityPriority = .low
        }
        #endif
    }

    enum Rank { case keep, standard, first }
}

extension UIViewController {

    /// Whether this screen's bars run down a side edge right now: the edge the
    /// system prefers, less the one case the app takes it away, while the
    /// library and the player share the window and the split's own pane keeps
    /// horizontal bars.
    @MainActor
    var showsVerticalBar: Bool {
        guard VerticalBar.isPresent(in: traitCollection) else { return false }
        var candidate: UIViewController? = self
        while let controller = candidate {
            if let root = controller as? RootContainerViewController { return !root.isSplit }
            candidate = controller.parent
        }
        return true
    }
}

/// What a screen keeps under the thumb while the system draws its bars down a
/// side edge: the rooms this screen has beside it and the one action it is for,
/// as plain bar items with an icon and a title. Nothing shows without a vertical
/// bar, where the same screens keep their controls at the top.
///
/// The items are handed to the navigation controller as its toolbar items and
/// the toolbar is shown only while the bar is vertical, so a horizontal bar
/// draws none of it and no screen loses the room a strip under the content
/// would eat. A short bar, such as the outer display held sideways, moves what
/// does not fit into the navigation bar's overflow rather than clipping it.
@MainActor
final class BarFoot {

    private let items: [UIBarButtonItem]
    private(set) var isVertical = false

    init(_ items: [UIBarButtonItem]) {
        self.items = items
    }

    /// One room or action at the foot of the bar, with an icon and a title so
    /// it reads as both a picture and a word, and a label for VoiceOver that
    /// does not depend on the title being drawn.
    static func item(
        _ title: String, _ symbol: String, rank: VerticalBar.Rank = .standard,
        action: @escaping @MainActor () -> Void
    ) -> UIBarButtonItem {
        let item = UIBarButtonItem(
            primaryAction: UIAction(title: title, image: UIImage(systemName: symbol)) { _ in action() }
        )
        item.accessibilityLabel = title
        item.title = title
        VerticalBar.rank(item, rank)
        return item
    }

    /// Takes in whether the bar is vertical now and says whether that changed,
    /// so the screen knows to hand the toolbar over again.
    @discardableResult
    func read(_ vertical: Bool) -> Bool {
        guard vertical != isVertical else { return false }
        isVertical = vertical
        return true
    }

    /// Puts the items at the foot of the bar, or takes the toolbar away.
    func apply(to navigation: UINavigationController?, on viewController: UIViewController) {
        guard let navigation, navigation.topViewController === viewController else { return }
        viewController.setToolbarItems(isVertical ? items : nil, animated: false)
        guard navigation.isToolbarHidden == isVertical else { return }
        navigation.setToolbarHidden(!isVertical, animated: false)
    }

    /// Watches the traits and hands the toolbar over whenever the bar moves, so
    /// a screen that gained or lost the vertical bar shows or hides its foot.
    func watch(_ controller: UIViewController, changed: @escaping @MainActor () -> Void) {
        VerticalBar.observe(controller) { [weak self, weak controller] observed in
            guard let self, let controller, self.read(observed.showsVerticalBar) else { return }
            self.apply(to: controller.navigationController, on: controller)
            changed()
        }
    }
}
