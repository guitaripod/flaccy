import FlaccyCore
import UIKit

/// What Flaccy Server is and how to get it, while the TV goes on looking: the moment the new server starts, its name appears here.
final class TVSetupGuideViewController: TVConnectPage {

    private static let guideURL = URL(string: "https://midgarcorp.cc/flaccy/server")!
    private let browser = TVServerBrowser()
    private let found = TVOptionList()

    override func viewDidLoad() {
        super.viewDidLoad()
        say(
            String(localized: "Your computer plays here"),
            [
                String(localized: "Flaccy Server costs nothing, and your music stays on your own devices."),
                String(localized: "On a Mac, open Flaccy, choose Settings › Servers and turn on Share this Mac’s library. On Windows, Linux or a NAS, follow the guide on your phone."),
            ].joined(separator: "\n\n"),
            symbol: "server.rack"
        )
        say(hint: String(localized: "Leave this open. Your server appears here as soon as it runs."))
        let code = TVQRCodeView(url: Self.guideURL, side: 420, caption: String(localized: "Point your phone’s camera at the code for the setup guide."))
        let sample = TVButton(HomeCopy.playSampleAlbum, symbol: "play.fill") { TVSample.start() }
        sample.isHidden = !Library.shared.albums.isEmpty
        fill(UIStackView.tv(.vertical, spacing: 40, alignment: .center, [found, code, sample]))
        found.widthAnchor.constraint(equalToConstant: 700).isActive = true
        found.isHidden = true
        browser.onChange = { [weak self] in self?.render() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        browser.start()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        browser.stop()
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { found.isHidden ? super.preferredFocusEnvironments : [found] }

    private func render() {
        let servers = browser.servers.prefix(2)
        found.show(servers.map { server in
            .init(id: server.id, content: .init(symbol: "server.rack", title: server.name, detail: String(localized: "Ready. Press to connect."))) { [weak self] in
                self?.navigationController?.pushViewController(TVPairingViewController(addresses: server.addresses, name: server.name), animated: true)
            }
        })
        UIView.animate(withDuration: TVMetrics.Duration.fade) { self.found.isHidden = servers.isEmpty }
        if !servers.isEmpty { setNeedsFocusUpdate() }
    }
}
