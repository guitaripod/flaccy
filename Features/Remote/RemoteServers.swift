import FlaccyCore
import FlaccyEngine
import Foundation

/// How the person proves who they are to a server they add.
nonisolated enum RemoteAuthentication: Sendable, Equatable {
    case apiKey(String)
    case password(username: String, password: String)

    var kind: RemoteAuthKind {
        switch self {
        case .apiKey: .apiKey
        case .password: .password
        }
    }

    var username: String {
        switch self {
        case .apiKey: ""
        case .password(let username, _): username
        }
    }

    var secret: String {
        switch self {
        case .apiKey(let key): key
        case .password(_, let password): password
        }
    }

    var credentials: SubsonicCredentials {
        switch self {
        case .apiKey(let key): .apiKey(key)
        case .password(let username, let password): .password(username: username, password: password)
        }
    }
}

/// What a server says it is, worded for the Add Server sheet: "Navidrome 0.64.2 · OpenSubsonic", and the address it was
/// found at, which can differ from the one typed.
nonisolated struct RemoteServerSummary: Sendable, Equatable {
    let type: String?
    let version: String?
    let isOpenSubsonic: Bool
    let base: URL

    var text: String {
        let family = isOpenSubsonic ? "OpenSubsonic" : "Subsonic"
        let name = [type.map(Self.displayName), version.map(Self.cleanVersion)].compactMap { $0 }.joined(separator: " ")
        return name.isEmpty ? family : [name, family].joinedByDots()
    }

    private static func displayName(_ type: String) -> String {
        type.prefix(1).uppercased() + type.dropFirst()
    }

    private static func cleanVersion(_ version: String) -> String {
        version.split(separator: " ").first.map(String.init) ?? version
    }
}

/// The music servers the person added: what is known of each in the database, its secret in the
/// Keychain, and the client that talks to it.
actor RemoteServers {

    static let shared = RemoteServers()

    static let didChange = Notification.Name("RemoteServersDidChange")

    private let database: DatabaseManager
    private let credentialStore: RemoteCredentialStore
    private let finder: MusicServerFinder
    private var clients: [String: SubsonicClient] = [:]

    init(
        database: DatabaseManager = .shared, credentialStore: RemoteCredentialStore = .shared, finder: MusicServerFinder = MusicServerFinder()
    ) {
        self.database = database
        self.credentialStore = credentialStore
        self.finder = finder
    }

    func list() throws -> [RemoteServerRecord] {
        try database.fetchRemoteServers()
    }

    func server(id: String) throws -> RemoteServerRecord? {
        try database.fetchRemoteServer(id: id)
    }

    /// The host a person would recognise a server by, for messages.
    func displayHost(for id: String) -> String {
        guard let record = try? database.fetchRemoteServer(id: id), let url = URL(string: record.baseURL) else { return id }
        return url.host ?? record.baseURL
    }

    /// Whether a server answers right now, asked of the server itself. One that answers with a refusal answers.
    func answers(id: String) async -> Bool {
        guard let client = try? client(for: id) else { return false }
        let answered: Bool
        do {
            _ = try await client.ping()
            answered = true
        } catch RemoteFailure.unreachable, RemoteFailure.notSubsonic {
            answered = false
        } catch RemoteFailure.httpStatus(let status, _) {
            answered = !RemoteFetchRetry.isTransient(httpStatus: status)
        } catch {
            answered = true
        }
        RemoteAvailability.shared.setReachable(serverID: id, answered)
        return answered
    }

    /// The client for a server, built once from its row and its Keychain secret.
    func client(for id: String) throws -> SubsonicClient {
        if let known = clients[id] { return known }
        guard let record = try database.fetchRemoteServer(id: id), let base = URL(string: record.baseURL) else {
            throw RemoteFailure.songMissing
        }
        guard let secret = credentialStore.secret(for: id) else {
            throw record.auth == .apiKey
                ? RemoteFailure.wrongAPIKey(host: base.host ?? record.baseURL)
                : RemoteFailure.wrongPassword(host: base.host ?? record.baseURL)
        }
        let credentials: SubsonicCredentials = record.auth == .apiKey
            ? .apiKey(secret)
            : .password(username: record.username, password: secret)
        let client = SubsonicClient(serverID: id, base: base, credentials: credentials, pin: record.certificatePin)
        clients[id] = client
        return client
    }

    /// Where to sign in for an address: at the music server found from what a person typed, or at the address itself when
    /// none is, so that signing in there says why, or when it `isExact` because the server gave it. Nobody is signed in to
    /// another place that turned out to be no music server.
    private func base(from address: String, isExact: Bool = false) async throws -> URL {
        guard let typed = ServerAddress.normalize(address) else { throw RemoteFailure.invalidAddress }
        guard !isExact else { return typed }
        switch await finder.find(from: address) {
        case .subsonic(let found): return found
        case .jellyfin(let found): throw RemoteFailure.jellyfinWithoutSubfin(host: found.host ?? found.absoluteString)
        case .website(let found) where found != typed: throw RemoteFailure.notSubsonic(host: found.host ?? found.absoluteString)
        case .website, nil: return typed
        }
    }

    /// Asks a server who it is without saving anything: the server is found from the address, pinged, and its
    /// OpenSubsonic extensions read. Throws the `RemoteFailure` the Add Server sheet shows.
    func test(address: String, authentication: RemoteAuthentication) async throws -> RemoteServerSummary {
        let base = try await base(from: address)
        let probe = SubsonicClient(serverID: "test", base: base, credentials: authentication.credentials)
        let hello = try await probe.ping()
        let extensions = try await probe.extensions()
        return RemoteServerSummary(
            type: hello.type, version: hello.serverVersion, isOpenSubsonic: hello.openSubsonic == true || !extensions.isEmpty,
            base: base
        )
    }

    /// Pings every server so the library knows which of them can be reached right now.
    func refreshReachability() async {
        for record in (try? list()) ?? [] {
            guard let client = try? client(for: record.id) else { continue }
            do {
                _ = try await client.ping()
                RemoteAvailability.shared.setReachable(serverID: record.id, true)
            } catch let failure as RemoteFailure {
                switch failure {
                case .unreachable, .tlsFailure: RemoteAvailability.shared.setReachable(serverID: record.id, false)
                default: RemoteAvailability.shared.setReachable(serverID: record.id, true)
                }
            } catch {
                RemoteAvailability.shared.setReachable(serverID: record.id, false)
            }
        }
    }

    /// Adds a server after proving it answers: finds it from the address, pings it, reads its
    /// OpenSubsonic extensions, and only then stores the row and the secret. A server already
    /// added under the same address and user gets the new secret instead of a second copy.
    /// A `serverType` means the server gave its own address, which is taken as it is.
    /// The catalog sync starts on its own; await `RemoteCatalogSync.sync` to wait for it.
    @discardableResult
    func add(
        address: String, name: String? = nil, authentication: RemoteAuthentication, serverType: String? = nil, pin: String? = nil
    ) async throws -> RemoteServerRecord {
        let base = try await base(from: address, isExact: serverType != nil)
        let visitor = SubsonicClient(serverID: "", base: base, credentials: authentication.credentials, pin: pin)
        let hello = try await visitor.ping()
        let extensions = try await visitor.extensions()
        try Task.checkCancellation()
        let existing = try row(of: base, username: authentication.username)
        let id = existing?.id ?? UUID().uuidString.lowercased()
        let probe = SubsonicClient(serverID: id, base: base, credentials: authentication.credentials, pin: pin)
        try credentialStore.setSecret(authentication.secret, for: id)
        var record = existing ?? RemoteServerRecord(
            id: id,
            name: name ?? probe.host,
            baseURL: base.absoluteString,
            username: authentication.username,
            authKind: authentication.kind,
            addedAt: Date()
        )
        if let name { record.name = name }
        record.authKind = authentication.kind.rawValue
        record.certificatePin = pin
        record.serverType = serverType ?? hello.type
        record.serverVersion = hello.serverVersion
        record.extensionNames = extensions
        try database.saveRemoteServer(record)
        clients[id] = probe
        RemoteLog.info("Added server \(record.name) (\(record.serverType ?? "unknown") \(record.serverVersion ?? ""))")
        await announceChange()
        Task { _ = try? await RemoteCatalogSync.shared.sync(serverID: id) }
        return record
    }

    /// The row a server already has. It is looked up once the server has answered, with nothing awaited before it is saved: two
    /// adds of one server at the same moment end in one row and never in its songs twice.
    private func row(of base: URL, username: String) throws -> RemoteServerRecord? {
        try list().first { ServerAddress.isSame($0.baseURL, base.absoluteString) && $0.username == username }
    }

    /// Changes a server's name, address or secret. A new address or secret is checked first.
    @discardableResult
    func update(
        id: String, name: String? = nil, address: String? = nil, authentication: RemoteAuthentication? = nil
    ) async throws -> RemoteServerRecord {
        guard var record = try database.fetchRemoteServer(id: id) else { throw RemoteFailure.songMissing }
        if address != nil || authentication != nil {
            let target = try address.map { text -> URL in
                guard let url = ServerAddress.normalize(text) else { throw RemoteFailure.invalidAddress }
                return url
            } ?? URL(string: record.baseURL)
            guard let base = target else { throw RemoteFailure.invalidAddress }
            let credentials: SubsonicCredentials
            if let authentication {
                credentials = authentication.credentials
            } else if let secret = credentialStore.secret(for: id) {
                credentials = record.auth == .apiKey ? .apiKey(secret) : .password(username: record.username, password: secret)
            } else {
                throw RemoteFailure.wrongPassword(host: base.host ?? record.baseURL)
            }
            let probe = SubsonicClient(serverID: id, base: base, credentials: credentials, pin: record.certificatePin)
            let hello = try await probe.ping()
            record.extensionNames = try await probe.extensions()
            record.serverType = hello.type
            record.serverVersion = hello.serverVersion
            record.baseURL = base.absoluteString
            if let authentication {
                try credentialStore.setSecret(authentication.secret, for: id)
                record.username = authentication.username
                record.authKind = authentication.kind.rawValue
            }
            clients[id] = probe
        }
        if let name { record.name = name }
        try database.saveRemoteServer(record)
        await announceChange()
        return record
    }

    /// Reaches a server at another of its own addresses from now on, once it has answered there. Its songs, sign-in and name stay.
    func relocate(id: String, to base: URL, pin: String?, secret renewed: String? = nil) async throws {
        guard var record = try database.fetchRemoteServer(id: id), record.baseURL != base.absoluteString else { return }
        guard let secret = renewed ?? credentialStore.secret(for: id) else { throw RemoteFailure.keychain }
        let credentials: SubsonicCredentials = record.auth == .apiKey
            ? .apiKey(secret)
            : .password(username: record.username, password: secret)
        let probe = SubsonicClient(serverID: id, base: base, credentials: credentials, pin: pin)
        _ = try await probe.ping()
        if renewed != nil { try credentialStore.setSecret(secret, for: id) }
        record.baseURL = base.absoluteString
        record.certificatePin = pin
        try database.saveRemoteServer(record)
        clients[id] = probe
        RemoteAvailability.shared.setReachable(serverID: id, true)
        RemoteLog.info("Server \(record.name) moved to another of its addresses")
        await announceChange()
    }

    /// Removes a server and everything that came from it: its songs, the playlist places that
    /// held them, its cached and pinned files and its Keychain secret.
    func remove(id: String) async throws {
        await RemoteCatalogSync.shared.cancel(serverID: id)
        let paths = try database.deleteRemoteServer(id: id)
        await RemoteStreamCache.shared.removeAll(serverID: id)
        credentialStore.removeSecret(for: id)
        clients[id] = nil
        RemoteSyncStatus.shared.forget(serverID: id)
        RemoteCatalogSync.forgetMarker(serverID: id)
        RemoteSongDirectory.shared.invalidate(paths: paths)
        RemoteLog.info("Removed server \(id) with \(paths.count) songs")
        await RemoteCatalogSync.shared.publishRemoval(paths: paths)
        await announceChange()
    }

    private func announceChange() async {
        await MainActor.run {
            NotificationCenter.default.post(name: Self.didChange, object: nil)
        }
    }
}
