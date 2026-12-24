import FlaccyCore
import UIKit

/// What an album's page keeps under the thumb while the bars run down a side edge: the two buttons of its head, which
/// scrolls out of sight as the page is read.
final class DiscoverAlbumFoot {

    private let get: UIBarButtonItem
    private let main: UIBarButtonItem
    private let foot: BarFoot

    init(on page: UIViewController, get: @escaping @MainActor () -> Void, main: @escaping @MainActor () -> Void) {
        self.get = BarFoot.item(DiscoverCopy.getIt, DiscoverActionRow.getSymbol, action: get)
        self.main = BarFoot.item(DiscoverCopy.wantlistButton, DiscoverActionRow.symbol(at: .none), rank: .keep, action: main)
        foot = BarFoot([self.get, self.main])
        foot.watch(page) { [weak page] in page?.view.setNeedsLayout() }
    }

    func stand(on page: UIViewController) {
        foot.read(page.showsVerticalBar)
        foot.apply(to: page.navigationController, on: page)
    }

    /// Follows where the album stands with the person, as the buttons of the head do.
    func show(_ place: Discover.Place, canGet: Bool) {
        main.title = DiscoverActionRow.title(at: place)
        main.image = UIImage(systemName: DiscoverActionRow.symbol(at: place))
        main.accessibilityLabel = DiscoverActionRow.spoken(at: place)
        get.isHidden = place == .owned && !canGet
    }
}
