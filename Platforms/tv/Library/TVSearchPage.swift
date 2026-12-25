import UIKit

/// The place of Search among the tabs. The system's search page never comes back once it is left while it is still arriving, as
/// it is by everyone who passes over its tab on the way to the next one. So it arrives when the person has stopped here, and is
/// made anew when it is missing.
final class TVSearchPage: UIViewController {

    private static let settles: Duration = .milliseconds(180)
    private var search: UISearchController?
    private var container: UISearchContainerViewController?
    private var arriving: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        arriving?.cancel()
        arriving = Task { [weak self] in
            try? await Task.sleep(for: Self.settles)
            guard !Task.isCancelled else { return }
            self?.showSearch()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        arriving?.cancel()
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { container.map { [$0] } ?? [] }

    private func showSearch() {
        guard search?.view.window == nil else { return }
        let typed = search?.searchBar.text
        if let container {
            container.willMove(toParent: nil)
            container.view.removeFromSuperview()
            container.removeFromParent()
        }
        let search = TVSearchViewController.makeSearch()
        search.searchBar.text = typed
        let container = UISearchContainerViewController(searchController: search)
        container.view.backgroundColor = .clear
        addChild(container)
        container.view.frame = view.bounds
        container.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(container.view)
        container.didMove(toParent: self)
        self.search = search
        self.container = container
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        container.view.alpha = 0
        UIView.animate(withDuration: TVMetrics.Duration.fade, delay: 0, options: .allowUserInteraction) { container.view.alpha = 1 }
    }
}
