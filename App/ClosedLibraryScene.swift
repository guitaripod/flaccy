import MidgarBoardUI
import UIKit

/// Has the app's scene while the library cannot be opened: its page says why, and once the library is open the scene goes
/// back to its own delegate, which connects it as on any other launch.
final class ClosedLibraryScene: NSObject, UIWindowSceneDelegate {

    var window: UIWindow?
    private let page = ClosedLibraryViewController()

    /// Takes `scene` from `delegate` until the library is open.
    static func take(
        _ scene: UIWindowScene, from delegate: UIWindowSceneDelegate, session: UISceneSession, options: UIScene.ConnectionOptions
    ) {
        let closed = ClosedLibraryScene()
        let window = UIWindow(windowScene: scene)
        AppTheme.shared.prepare()
        AppTheme.shared.dress(window)
        window.rootViewController = closed.page
        window.makeKeyAndVisible()
        closed.window = window
        scene.delegate = closed
        LibraryGate.shared.whenOpen { [weak scene] in
            guard let scene else { return }
            scene.delegate = delegate
            delegate.scene?(scene, willConnectTo: session, options: options)
            if scene.activationState == .foregroundActive { delegate.sceneDidBecomeActive?(scene) }
        }
    }

    /// Tries again on the way back to Flaccy, since the person may have made room meanwhile.
    func sceneWillEnterForeground(_ scene: UIScene) {
        guard !LibraryGate.shared.open() else { return }
        page.sayWhy()
    }

    func windowScene(
        _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(MidgarBugBoard.handle(shortcutItem))
    }
}

/// The page in place of Flaccy's own while the library cannot be opened: what stands in the way, what helps, and that
/// nothing is lost.
final class ClosedLibraryViewController: UIViewController {

    /// How long a try is seen to take, so that one that changes nothing does not look like a button that does nothing.
    private static let tryTime: Duration = .milliseconds(600)

    private let page = UIContentUnavailableView(configuration: .empty())
    private let feedback = UINotificationFeedbackGenerator()
    private var isTrying = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let scroll = UIScrollView()
        scroll.addSubview(page)
        view.addSubview(scroll)
        for view in [scroll, page] { view.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            page.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            page.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            page.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            page.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            page.heightAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.heightAnchor),
        ])
        sayWhy()
    }

    /// Shows what the last try met.
    func sayWhy() {
        let obstacle = LibraryGate.shared.obstacle
        var said = UIContentUnavailableConfiguration.empty()
        said.image = UIImage(systemName: obstacle == .noSpace ? "externaldrive.badge.exclamationmark" : "exclamationmark.triangle")
        said.text = ClosedLibraryCopy.title
        said.secondaryText = ClosedLibraryCopy.message(obstacle)
        said.button = .borderedProminent()
        said.button.attributedTitle = Self.centered(String(localized: "Try Again"))
        said.button.showsActivityIndicator = isTrying
        said.button.imagePadding = 8
        said.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.tryAgain() }
        said.secondaryButton = .plain()
        said.secondaryButton.attributedTitle = Self.centered(MidgarBugBoard.title)
        said.secondaryButtonProperties.primaryAction = UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            MidgarBugBoard.open(from: self, writing: ClosedLibraryCopy.report(obstacle))
        }
        page.configuration = said
    }

    /// The words of a button in its middle on every line, where a long title that goes on to a second one at the largest
    /// text sizes would otherwise start at the side.
    private static func centered(_ title: String) -> AttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        return AttributedString(NSAttributedString(string: title, attributes: [.paragraphStyle: style]))
    }

    private func tryAgain() {
        guard !isTrying else { return }
        isTrying = true
        sayWhy()
        feedback.prepare()
        Task {
            try? await Task.sleep(for: Self.tryTime)
            isTrying = false
            guard !LibraryGate.shared.tryAgain() else { return feedback.notificationOccurred(.success) }
            feedback.notificationOccurred(.error)
            sayWhy()
            UIAccessibility.post(notification: .announcement, argument: ClosedLibraryCopy.message(LibraryGate.shared.obstacle))
        }
    }
}
