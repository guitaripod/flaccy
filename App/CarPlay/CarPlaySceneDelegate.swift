import CarPlay
import FlaccyCore
import MidgarCore
import UIKit

/// The car's own scene. It lives beside the phone's `SceneDelegate` and owns nothing of it: CarPlay can connect with
/// Flaccy closed on the phone, so everything it shows is read from the indexed library and the shared player.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {

    private var browser: CarPlayBrowser?

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        MidgarLog.info("CarPlay connected", category: .ui)
        let browser = CarPlayBrowser(interface: interfaceController)
        self.browser = browser
        browser.start()
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnectInterfaceController interfaceController: CPInterfaceController
    ) {
        MidgarLog.info("CarPlay disconnected", category: .ui)
        browser?.stop()
        browser = nil
    }
}
