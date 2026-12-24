import CarPlay
import UIKit

/// The scene iOS opens when the iPhone meets a CarPlay screen, with or without the phone's own window.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {

    private var browser: CarPlayBrowser?
    private weak var interface: CPInterfaceController?

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        interface = interfaceController
        if !LibraryGate.shared.open() { sayLibraryIsClosed(on: interfaceController) }
        LibraryGate.shared.whenOpen { [weak self, weak interfaceController] in
            guard let self, let interfaceController, interface === interfaceController else { return }
            let browser = CarPlayBrowser(interface: interfaceController)
            self.browser = browser
            browser.start()
        }
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnectInterfaceController interfaceController: CPInterfaceController
    ) {
        browser?.stop()
        browser = nil
        interface = nil
    }

    /// An empty list that names the trouble and sends the driver to the iPhone, which says what helps.
    private func sayLibraryIsClosed(on interface: CPInterfaceController) {
        let page = CPListTemplate(title: nil, sections: [])
        page.emptyViewTitleVariants = [ClosedLibraryCopy.title]
        page.emptyViewSubtitleVariants = [CarPlayCopy.openOnPhoneToSeeWhy]
        interface.setRootTemplate(page, animated: false, completion: nil)
    }
}
