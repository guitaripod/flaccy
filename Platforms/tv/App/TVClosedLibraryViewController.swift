import FlaccyCore
import MidgarBoardUI
import UIKit

/// Why the library cannot be opened, with another try and a way to tell me.
final class TVClosedLibraryViewController: UIViewController {

    private let status = TVStatusView()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(status)
        status.pin(to: view, insets: NSDirectionalEdgeInsets(top: 60, leading: TVMetrics.side, bottom: 60, trailing: TVMetrics.side))
        refresh()
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { [status] }

    private func refresh() {
        status.show(
            symbol: "externaldrive.badge.exclamationmark", title: ClosedLibraryCopy.title,
            body: ClosedLibraryCopy.message(LibraryGate.shared.obstacle),
            actions: [
                .init(title: String(localized: "Try Again"), symbol: "arrow.clockwise") { [weak self] in
                    if !LibraryGate.shared.tryAgain() { self?.refresh() }
                },
                .init(title: MidgarBugBoard.title, symbol: MidgarBugBoard.symbolName) { [weak self] in
                    guard let self else { return }
                    MidgarBugBoard.open(from: self)
                },
                .init(title: HomeCopy.settings, symbol: "gearshape") { [weak self] in
                    self?.navigationController?.pushViewController(TVSettingsViewController(), animated: true)
                },
            ]
        )
    }
}
