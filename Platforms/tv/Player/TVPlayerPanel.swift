import UIKit

/// What opens beside the player: the lyrics, the queue, or the devices the music can play on.
enum TVPlayerPanel: Equatable {
    case lyrics
    case queue
    case devices
}

/// A panel's page. The player holds one at a time and tells it when the song or its place changes.
class TVPlayerPanelViewController: UIViewController {

    let heading = UILabel.tv(font: TVFont.title)
    let note = UILabel.tv(font: TVFont.caption, color: TVColor.secondInk, lines: 2)
    let status = TVStatusView()
    private(set) lazy var top = UIStackView.tv(.vertical, spacing: 4, [heading, note])

    /// Whether the person is reading the panel rather than working the controls.
    var hasFocus: Bool {
        (UIFocusSystem.focusSystem(for: view)?.focusedItem as? UIView)?.isDescendant(of: view) ?? false
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        heading.accessibilityTraits = .header
        view.addSubview(status)
        status.pin(to: view)
        status.isHidden = true
    }

    func songChanged() {}
    func timeChanged(_ time: TimeInterval) {}
}
