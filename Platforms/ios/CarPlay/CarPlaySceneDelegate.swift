import CarPlay
import UIKit

/// The scene iOS opens when the iPhone meets a CarPlay screen, with or without the phone's own window.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {

    private var browser: CarPlayBrowser?

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        let browser = CarPlayBrowser(interface: interfaceController)
        self.browser = browser
        browser.start()
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnectInterfaceController interfaceController: CPInterfaceController
    ) {
        browser?.stop()
        browser = nil
    }
}
