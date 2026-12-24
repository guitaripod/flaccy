import Foundation
import Network

/// A web server on this device's own address for tests: it answers each path with what the test says, 404 with a page for a
/// path the test does not know, and nothing at all to a connection that does not speak HTTP, such as the start of TLS.
nonisolated final class LoopbackServer: @unchecked Sendable {

    struct Answer: Sendable {
        var status = 200
        var type = "application/json"
        var body: String
        var picture: Data?
        /// The tag it goes out with. Whoever sends the same one back is told that nothing changed.
        var tag: String?

        static let missing = Answer(status: 404, type: "text/html", body: "<html>404</html>")
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "LoopbackServer")
    private let answer: @Sendable (URLComponents) -> Answer?
    private let lock = NSLock()
    private var heads: [String] = []

    var port: UInt16 { listener.port?.rawValue ?? 0 }

    /// The line and headers of every request so far.
    var requests: [String] { lock.withLock { heads } }

    /// What every request so far asked for, unescaped.
    var asked: [String] {
        requests.compactMap { $0.split(separator: " ").dropFirst().first.flatMap { String($0).removingPercentEncoding } }
    }

    init(answer: @escaping @Sendable (URLComponents) -> Answer?) throws {
        self.answer = answer
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async {
        await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
            listener.stateUpdateHandler = { [listener] state in
                guard case .ready = state else { return }
                listener.stateUpdateHandler = nil
                ready.resume()
            }
            listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, _, _ in
            guard let head = data.flatMap({ String(data: $0, encoding: .utf8) }), head.hasPrefix("GET "),
                  let target = head.split(separator: " ").dropFirst().first, let components = URLComponents(string: String(target))
            else { return connection.cancel() }
            lock.withLock { heads.append(head) }
            let reply = answer(components) ?? .missing
            let isKnown = reply.tag.map { head.lowercased().contains("if-none-match: \($0.lowercased())") } ?? false
            let body = isKnown ? Data() : reply.picture ?? Data(reply.body.utf8)
            let tag = reply.tag.map { "ETag: \($0)\r\n" } ?? ""
            let top = "HTTP/1.1 \(isKnown ? 304 : reply.status) X\r\nContent-Type: \(reply.type)\r\n\(tag)Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(top.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
