import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore
import UIKit

/// Keeps this Apple TV with its Flaccy Server. The library of an app on tvOS is only a cache the system may empty, so where the
/// server is, and which device this is there, is remembered apart from it: after a purge the TV signs itself in again and brings
/// the library back without anybody typing a thing. It also follows a server between its addresses, from the home network to
/// Tailscale and back.
@MainActor
final class TVServerKeeper {

    /// What the TV remembers of its server. The token is not here: it stays in the Keychain.
    nonisolated struct Memory: Codable, Hashable, Sendable {
        var name: String
        var book: ServerAddressBook
        var device: String
        var user: ServerUser
    }

    enum Phase: Equatable {
        case idle
        /// The library was emptied by the system and is being brought back.
        case restoring(server: String)
        /// It cannot be brought back yet; the TV goes on trying.
        case waiting(server: String, ServerSetupFailure)
        /// The server no longer knows this Apple TV.
        case removed(server: String)
    }

    static let shared = TVServerKeeper()
    static let didChange = Notification.Name("TVServerKeeperDidChange")
    private static let key = "flaccy.tv.server"
    private static let retryEvery: Duration = .seconds(15)

    private(set) var phase: Phase = .idle {
        didSet {
            guard phase != oldValue else { return }
            NotificationCenter.default.post(name: Self.didChange, object: nil)
        }
    }

    private(set) var memory: Memory? {
        didSet { store() }
    }

    private let defaults: UserDefaults
    private let engine = ServerSyncService.engine
    private var observers: [NSObjectProtocol] = []
    private var round: Task<Void, Never>?
    private var loop: Task<Void, Never>?
    private var asking: Task<Void, Never>?
    private var toldRemovedFrom: String?
    /// While the person's own Disconnect is under way, a server that goes missing is no trouble.
    private var isLeaving = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        memory = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Memory.self, from: $0) }
    }

    /// Whether this TV belongs to a server, even while its library is still on the way back.
    var hasServer: Bool {
        engine.connectedServer != nil || memory != nil
    }

    var serverName: String? {
        engine.connectedServer?.name ?? memory?.name
    }

    /// The server that no longer knows this Apple TV, or nil.
    var removedFrom: String? {
        if case .removed(let server) = phase { return server }
        if case .deviceRemoved = FlaccyServerStatusStore.shared.status { return serverName }
        return nil
    }

    /// Starts watching the server. Called once the library is open.
    func launched() {
        rememberConnection()
        if engine.connectedServer == nil, let memory { phase = .restoring(server: memory.name) }
        for name in [FlaccyServerStatusStore.didChange, RemoteAvailability.didChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reactToTrouble() }
            })
        }
        check()
        keepChecking()
    }

    func becameActive() {
        check()
    }

    /// Looks after the connection now: signs in again after a purge, finds the server at another address, adds its music.
    func check() {
        guard round == nil, hasServer, !isLeaving else { return }
        round = Task { [weak self] in
            await self?.look()
            self?.round = nil
        }
    }

    /// The person asked for another try: the connection is looked at, the music read again, and what came of it said.
    func lookAgain() {
        guard asking == nil, let name = serverName else { return }
        TVRouter.shared.toast(String(localized: "Contacting \(name)…"))
        asking = Task { [weak self, engine] in
            self?.check()
            await self?.round?.value
            await engine.syncNow()
            await RemoteServers.shared.refreshReachability()
            let reading = await Self.readMusic()
            self?.asking = nil
            self?.sayWhatCame(of: name, reading: reading)
        }
    }

    /// What a fresh look at the server's songs found; nil when the library holds none of its music yet.
    private static func readMusic() async -> Result<RemoteSyncReport, any Error>? {
        guard let record = FlaccyServerLibrary.record() else { return nil }
        do {
            return .success(try await RemoteCatalogSync.shared.sync(serverID: record.id))
        } catch {
            return .failure(error)
        }
    }

    private func sayWhatCame(of name: String, reading: Result<RemoteSyncReport, any Error>?) {
        guard !isLeaving else { return }
        guard removedFrom == nil else { return TVRouter.shared.toast(TVServerCopy.removedTitle(name), style: .error) }
        let status = FlaccyServerStatusStore.shared.status
        if isInTrouble {
            TVRouter.shared.toast(FailureCopy(.unreachable(server: name)).title, style: .error)
        } else if status.needsPerson, status != .notPro {
            TVRouter.shared.toast(status.statusLine, style: .error)
        } else if case .failure = reading {
            TVRouter.shared.toast(TVServerCopy.readingFailed(name), style: .error)
        } else if case .success(let report) = reading, report.inserted > 0 {
            TVRouter.shared.toast(String(localized: "New music from \(name) is here"), style: .success)
        } else {
            TVRouter.shared.toast(String(localized: "Nothing new on \(name)"), style: .success)
        }
    }

    /// Takes the place a person allowed this TV: starts the sync and adds the music.
    func join(_ admission: ServerAdmission, reach: ServerReach?, others: [ServerJoinAddress]) async throws -> Bool {
        let connection = try await engine.join(admission)
        memory = Memory(
            name: admission.serverName,
            book: ServerAddressBook(joined: ServerJoinAddress(url: admission.baseURL, pin: connection.pin), others: others, reach: reach),
            device: admission.device, user: admission.user
        )
        phase = .idle
        MidgarLog.info("This Apple TV joined its server, which it can find at \(memory?.book.addresses.count ?? 0) addresses", category: .sync)
        let hasMusic = await FlaccyServerSetupFollowUp().finish(
            ServerSetupConnection(
                serverName: connection.serverName, baseURL: connection.baseURL, pin: connection.pin, movedFrom: connection.movedFrom
            )
        )
        await leaveOtherServers()
        return hasMusic
    }

    /// An Apple TV plays from one server: the music of one it belonged to before goes when it joins another.
    private func leaveOtherServers() async {
        guard let current = FlaccyServerLibrary.record() else { return }
        for other in FlaccyServerLibrary.rows() where other.id != current.id {
            do {
                try await RemoteServers.shared.remove(id: other.id)
            } catch {
                MidgarLog.error("The music of a server this Apple TV left could not be removed: \(error.localizedDescription)", category: .sync)
            }
        }
    }

    /// Remembers a server that was joined with a code, where the sheet did the connecting.
    func rememberConnection() {
        guard !isLeaving, let server = engine.connectedServer, memory?.device != server.deviceID else { return }
        let address = ServerJoinAddress(url: server.url, pin: server.pin)
        memory = Memory(
            name: server.name, book: ServerAddressBook([address]), device: server.deviceID,
            user: ServerUser(id: "", name: "", role: .member)
        )
        phase = .idle
        Task { await leaveOtherServers() }
    }

    /// Leaves the server: its music, its playlists and the sign-in go from this TV, and the server keeps everything.
    func disconnect() async throws {
        isLeaving = true
        defer { isLeaving = false }
        round?.cancel()
        await round?.value
        let records = FlaccyServerLibrary.rows()
        try await engine.disconnect()
        forgetMemory()
        ServerMergeReporter.shared.cancel()
        FlaccyServerStatusStore.shared.forgetServer()
        ServerSyncLifecycle.shared.disconnected()
        for record in records { try await RemoteServers.shared.remove(id: record.id) }
        MidgarLog.info("This Apple TV left its server", category: .sync)
    }

    /// Lets go of a server that cannot be brought back, so another can be added.
    func forgetMemory() {
        memory = nil
        phase = .idle
    }

    private func store() {
        guard let memory, let data = try? JSONEncoder().encode(memory) else {
            defaults.removeObject(forKey: Self.key)
            return
        }
        defaults.set(data, forKey: Self.key)
    }

    private func keepChecking() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.retryEvery)
                guard let self else { return }
                if self.isInTrouble { self.check() } else { await self.lookForFirstSongs() }
            }
        }
    }

    /// Somebody who has just been told the server holds no music yet is adding some, so the TV asks far more often than it does
    /// once there is a library.
    private func lookForFirstSongs() async {
        guard Library.shared.albums.isEmpty, UIApplication.shared.applicationState == .active, asking == nil,
              let record = FlaccyServerLibrary.record()
        else { return }
        _ = try? await RemoteCatalogSync.shared.sync(serverID: record.id)
    }

    private func reactToTrouble() {
        guard !isLeaving else { return }
        rememberConnection()
        sayWhenRemoved()
        if isInTrouble { check() }
    }

    /// Wherever the person is, they hear once that the server let this Apple TV go; Home and Settings lead back in.
    private func sayWhenRemoved() {
        let server = removedFrom
        defer { toldRemovedFrom = server }
        guard let server, toldRemovedFrom != server else { return }
        TVRouter.shared.toast(TVServerCopy.removedTitle(server), style: .error)
    }

    /// Whether the library is missing, its music was never added, or the server does not answer where it was.
    private var isInTrouble: Bool {
        guard hasServer else { return false }
        guard engine.connectedServer != nil else { return true }
        guard let record = FlaccyServerLibrary.record() else { return true }
        if case .unreachable = FlaccyServerStatusStore.shared.status { return true }
        return RemoteAvailability.shared.isUnreachable(serverID: record.id)
    }

    private func look() async {
        guard let server = engine.connectedServer else {
            await signInAgain()
            return
        }
        guard let record = FlaccyServerLibrary.record() else {
            await addMusic(of: server)
            return
        }
        guard isInTrouble else { return }
        if await RemoteServers.shared.answers(id: record.id) {
            await engine.syncNow()
        } else {
            await followServer(server, record: record)
        }
    }

    private func addMusic(of server: ServerSyncServer) async {
        do {
            try await FlaccyServerLibrary.register(ServerSetupConnection(serverName: server.name, baseURL: server.url, pin: server.pin))
        } catch {
            MidgarLog.error("Adding the music of the server failed: \(error.localizedDescription)", category: .sync)
        }
    }

    /// Tries the server's other addresses and stays with the first where it still knows this TV.
    private func followServer(_ server: ServerSyncServer, record: RemoteServerRecord) async {
        guard let memory, let token = ServerSyncService.deviceToken(for: server.url) else { return }
        for address in memory.book.others(than: server.url) {
            guard !Task.isCancelled else { return }
            guard let hello = try? await Self.hello(at: address, token: token), hello.caller?.device == server.deviceID else { continue }
            do {
                try await RemoteServers.shared.relocate(id: record.id, to: address.url, pin: address.pin)
                try await engine.relocate(to: address.url, pin: address.pin)
                ServerSyncLifecycle.shared.connected()
                return
            } catch {
                MidgarLog.error("Following the server to another address failed: \(error.localizedDescription)", category: .sync)
            }
        }
    }

    /// After a purge: the same token, the same device, an empty library to fill again.
    private func signInAgain() async {
        guard let memory else { return }
        guard let held = Self.token(for: memory.book) else {
            MidgarLog.error("The library is gone and so is this Apple TV's sign-in", category: .sync)
            phase = .removed(server: memory.name)
            return
        }
        if case .waiting = phase {} else { phase = .restoring(server: memory.name) }
        var failure = ServerSetupFailure.unreachable(server: memory.name)
        for address in memory.book.addresses {
            do {
                let hello = try await Self.hello(at: address, token: held)
                guard let caller = hello.caller, caller.device == memory.device else {
                    phase = .removed(server: memory.name)
                    return
                }
                try await bringBack(memory, at: address, token: held, hello: hello, role: caller.role)
                return
            } catch ServerSyncError.unauthorized {
                phase = .removed(server: memory.name)
                return
            } catch is CancellationError {
                return
            } catch {
                failure = ServerSetupFailure(error: error, server: memory.name)
            }
        }
        phase = .waiting(server: memory.name, failure)
    }

    private func bringBack(
        _ memory: Memory, at address: ServerJoinAddress, token: String, hello: ServerHello, role: ServerRole
    ) async throws {
        phase = .restoring(server: memory.name)
        let user = ServerUser(id: hello.caller?.user ?? memory.user.id, name: memory.user.name, role: role)
        let connection = try await engine.join(ServerAdmission(
            baseURL: address.url, pin: address.pin, serverName: memory.name, token: token, device: memory.device, user: user,
            incarnation: hello.incarnation, serverTimeMs: hello.serverTimeMs
        ))
        _ = await FlaccyServerSetupFollowUp().finish(
            ServerSetupConnection(
                serverName: connection.serverName, baseURL: connection.baseURL, pin: connection.pin, movedFrom: connection.movedFrom
            )
        )
        MidgarLog.info("Signed in again after the library was emptied by the system", category: .sync)
        phase = .idle
    }

    private static func hello(at address: ServerJoinAddress, token: String) async throws -> ServerHello {
        try await FlaccyServerClient(baseURL: address.url, token: token, trust: .forAddress(address.url, pin: address.pin)).hello()
    }

    private static func token(for book: ServerAddressBook) -> String? {
        book.addresses.lazy.compactMap { ServerSyncService.deviceToken(for: $0.url) }.first
    }
}
