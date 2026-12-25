import FlaccyCore
import Foundation
import MidgarCore
import Network

/// A Flaccy Server that announces itself on this network.
nonisolated struct TVFoundServer: Hashable, Sendable {
    let name: String
    let addresses: [ServerJoinAddress]

    var id: String { "server " + name + " " + (addresses.first?.url.absoluteString ?? "") }

    /// The host a person may recognise, under the server's name.
    var place: String { addresses.first?.url.host(percentEncoded: false) ?? "" }

    init?(_ result: NWBrowser.Result) {
        guard case .service(let name, _, _, _) = result.endpoint, case .bonjour(let record) = result.metadata else { return nil }
        self.init(name: name, entries: record.dictionary)
    }

    init?(name: String, entries: [String: String]) {
        let pin = entries["pin"].flatMap { $0.isEmpty ? nil : $0 }
        let addresses = [entries["url"], entries["alt"]].compactMap { $0 }.compactMap(URL.init(string:))
            .filter { $0.host(percentEncoded: false) != nil }.map { ServerJoinAddress(url: $0, pin: pin) }
        guard !addresses.isEmpty, !name.isEmpty else { return nil }
        self.name = name
        self.addresses = addresses
    }
}

/// Looks for Flaccy Servers on the home network, for as long as somebody holds it.
@MainActor
final class TVServerBrowser {

    private(set) var servers: [TVFoundServer] = []
    var onChange: (() -> Void)?

    private var browser: NWBrowser?
    private var isWanted = false

    func start() {
        isWanted = true
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_flaccy._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let found = results.compactMap(TVFoundServer.init)
            Task { @MainActor in self?.take(found) }
        }
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in self?.follow(state) }
        }
        browser.start(queue: .global(qos: .userInitiated))
        self.browser = browser
    }

    func stop() {
        isWanted = false
        letGo()
    }

    private func letGo() {
        browser?.cancel()
        browser = nil
    }

    private func take(_ found: [TVFoundServer]) {
        let sorted = Array(Set(found)).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        guard sorted != servers else { return }
        servers = sorted
        MidgarLog.info("Servers announcing themselves here: \(sorted.count)", category: .sync)
        onChange?()
    }

    /// A browser that fails, as after the network changed, is started again a moment later, if somebody still looks.
    private func follow(_ state: NWBrowser.State) {
        switch state {
        case .failed(let error), .waiting(let error):
            MidgarLog.notice("Looking for servers here stopped: \(error)", category: .sync)
            guard case .failed = state else { return }
            letGo()
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard let self, self.isWanted else { return }
                self.start()
            }
        default: break
        }
    }
}
