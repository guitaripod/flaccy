import FlaccyCore
import UIKit

/// The servers on this network, which find themselves, and the way to one that is somewhere else.
final class TVConnectViewController: TVConnectPage {

    private static let patience: Duration = .seconds(8)
    private let browser = TVServerBrowser()
    private let list = TVOptionList()
    private var waited = false
    /// Whether the focus goes to the first server that turns up, which it does until the person has moved it.
    private var leadsToServer = true
    private var waiting: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        say(
            TVServerCopy.connect, String(localized: "Flaccy Servers on your home network show up here by themselves. Pick yours."),
            symbol: "server.rack"
        )
        fill(list)
        browser.onChange = { [weak self] in self?.render() }
        render()
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { [list] }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        browser.start()
        waited = false
        render()
        waiting?.cancel()
        waiting = Task { [weak self] in
            try? await Task.sleep(for: Self.patience)
            guard !Task.isCancelled else { return }
            self?.waited = true
            self?.render()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        waiting?.cancel()
        browser.stop()
    }

    private func render() {
        let servers = browser.servers
        var options = servers.map { server in
            TVOptionList.Option(id: server.id, content: .init(symbol: "server.rack", title: server.name, detail: server.place)) { [weak self] in
                self?.pair(server.addresses, name: server.name)
            }
        }
        if servers.isEmpty {
            options.append(.init(id: "looking", content: .init(
                symbol: "dot.radiowaves.left.and.right", title: String(localized: "Looking for servers…"),
                detail: String(localized: "On the network this Apple TV is on"), isBusy: true, leadsOn: false
            )) {})
        }
        options.append(.init(id: "address", content: .init(
            symbol: "keyboard", title: String(localized: "Enter an Address"), detail: String(localized: "For a server you reach over Tailscale")
        )) { [weak self] in
            self?.navigationController?.pushViewController(TVAddressViewController(), animated: true)
        })
        options.append(.init(id: "guide", content: .init(
            symbol: "questionmark.circle", title: String(localized: "I Don’t Have a Server Yet"), detail: String(localized: "It’s free and takes a few minutes")
        )) { [weak self] in
            self?.navigationController?.pushViewController(TVSetupGuideViewController(), animated: true)
        })
        list.show(options)
        let isLost = servers.isEmpty && waited
        say(
            hint: isLost
                ? String(localized: "Nothing here yet. Is the computer with your music on, with Flaccy Server 1.9 or later? If it shares over Tailscale only, enter its address, or put this line in its configuration file and start it again:")
                : nil,
            command: isLost ? "lan = true" : nil
        )
        guard leadsToServer, !servers.isEmpty, view.window != nil else { return }
        view.layoutIfNeeded()
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        leadsToServer = false
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        if !context.focusHeading.isEmpty { leadsToServer = false }
    }

    private func pair(_ addresses: [ServerJoinAddress], name: String) {
        navigationController?.pushViewController(TVPairingViewController(addresses: addresses, name: name), animated: true)
    }
}
