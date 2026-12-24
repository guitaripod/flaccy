import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// The server's own screen on iPhone and Mac: Status, Library, Sync, Devices and Disconnect, as docs/server/UX.md section 4
/// words them. The screens render the properties and call the actions; `onChange` tells them to render again.
@MainActor
final class FlaccyServerDetailViewModel {

    nonisolated struct DeviceRow: Hashable, Identifiable {
        let id: String
        let name: String
        let isCurrent: Bool
        let lastSeen: String?
    }

    enum DevicesState: Equatable {
        case loading
        case loaded([DeviceRow])
        case failed(String)
    }

    /// The row about the songs on this device that the server also holds.
    enum MoveRow: Equatable {
        case hidden
        case offer(songs: Int, bytes: Int64)
        case moving(done: Int, total: Int)
    }

    /// What the server has looked up for every device, as far as this device could learn it.
    enum LookupsState: Equatable {
        case loading
        /// The server is too old to look anything up.
        case unsupported
        /// The server did not answer.
        case unavailable
        case loaded(FlaccyServerLookups)
    }

    var onChange: (() -> Void)?
    var onProRequested: (() -> Void)?

    private(set) var serverID: String
    private(set) var name: String
    private(set) var address: String
    private(set) var devices: DevicesState = .loading
    private(set) var moveRow: MoveRow = .hidden
    private(set) var lookups: LookupsState = .loading
    private var moveRefresh: Task<Void, Never>?
    private var lookupsRefresh: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private let engine = ServerSyncService.engine

    init(record: RemoteServerRecord) {
        serverID = record.id
        name = record.name
        address = FlaccyServerDetailViewModel.displayAddress(record.baseURL)
    }

    var statusLine: String {
        #if DEBUG
        if serverID == ServerPose.id { return ServerPose.status.statusLine }
        #endif
        return FlaccyServerStatusStore.shared.status.statusLine
    }

    /// When the last sync finished, for every state but up to date, whose status line already says it.
    var lastSyncedLine: String? {
        if case .upToDate = FlaccyServerStatusStore.shared.status { return nil }
        guard let date = FlaccyServerStatusStore.shared.lastSyncedAt else { return nil }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return String(localized: "Last synced \(formatter.string(from: date))")
    }

    var songsValue: String {
        Self.grouped(songCount)
    }

    private var songCount: Int {
        #if DEBUG
        if serverID == ServerPose.id { return ServerPose.songCount }
        #endif
        return (try? DatabaseManager.shared.fetchRemoteSongCounts()[serverID]) ?? 0
    }

    /// The albums with a cover, or a dash while the server has not said.
    var coversValue: String {
        guard case .loaded(let lookups) = lookups, lookups.enabled else { return "\u{2014}" }
        return Self.grouped(lookups.albums.found)
    }

    /// The songs with lyrics, or a dash while the server has not said.
    var lyricsValue: String {
        guard case .loaded(let lookups) = lookups, lookups.enabled else { return "\u{2014}" }
        return Self.grouped(lookups.lyrics.found)
    }

    /// One sentence under the numbers on what the server does for every device; nil while it is unknown.
    var lookupsLine: String? {
        switch lookups {
        case .loading, .unavailable:
            return nil
        case .unsupported:
            return String(localized: "Update \(name) to have it find covers and lyrics once for all your devices.")
        case .loaded(let lookups) where !lookups.enabled:
            return String(localized: "\(name) doesn\u{2019}t look up covers or lyrics. Set online_lookups = true in its config.toml to have it find them for all your devices.")
        case .loaded(let lookups) where lookups.waiting > 0:
            return String(localized: "\(name) is finding covers, artist photos and lyrics for \(lookups.waiting) more\u{2026}")
        case .loaded:
            return String(localized: "\(name) looked these up once for all your devices.")
        }
    }

    /// Asks the server how far its lookups have got, and again every 15 seconds while it is still finding things.
    func loadLookups() async {
        let state = await Self.fetchLookups(serverID: serverID)
        if state != lookups {
            lookups = state
            onChange?()
        }
        lookupsRefresh?.cancel()
        guard case .loaded(let loaded) = state, loaded.working else { return }
        lookupsRefresh = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled else { return }
            await self?.loadLookups()
        }
    }

    private static func fetchLookups(serverID: String) async -> LookupsState {
        do {
            let client = try await RemoteServers.shared.client(for: serverID)
            return .loaded(try await client.lookups())
        } catch RemoteFailure.httpStatus(404, _) {
            return .unsupported
        } catch {
            return .unavailable
        }
    }

    nonisolated static func grouped(_ value: Int) -> String {
        value.formatted(.number.grouping(.automatic))
    }

    var isLibraryShown: Bool {
        RemoteLibraryVisibility.isShown(serverID: serverID)
    }

    var isPro: Bool {
        PurchaseManager.shared.includesServerSync
    }

    var isSyncOn: Bool {
        FlaccyServerStatusStore.shared.status != .paused
    }

    var libraryToggleTitle: String {
        String(localized: "Show \(name)\u{2019}s music in my library")
    }

    var syncToggleTitle: String {
        String(localized: "Sync with \(name)")
    }

    var proRowTitle: String {
        String(localized: "Sync playlists, loves and history \u{00B7} Pro")
    }

    var disconnectTitle: String {
        String(localized: "Disconnect this device")
    }

    var disconnectMessage: String {
        #if os(macOS)
        String(localized: "This Mac stops syncing with \(name). Your playlists and history stay here, and \(name) keeps its copy.")
        #else
        DeviceKind.isPad ? String(localized: "This iPad stops syncing with \(name). Your playlists and history stay here, and \(name) keeps its copy.") : String(localized: "This iPhone stops syncing with \(name). Your playlists and history stay here, and \(name) keeps its copy.")
        #endif
    }

    var thisDeviceLabel: String {
        #if os(macOS)
        String(localized: "This Mac")
        #else
        DeviceKind.isPad ? String(localized: "This iPad") : String(localized: "This iPhone")
        #endif
    }

    func start() {
        #if DEBUG
        if serverID == ServerPose.id { return pose() }
        #endif
        let center = NotificationCenter.default
        let names = [
            FlaccyServerStatusStore.didChange, RemoteServers.didChange, PurchaseManager.stateDidChange,
            PurchaseManager.entitlementsDidLoad,
        ]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reloadRecord() }
            })
        }
        for name in [ServerMoveService.didChange, Library.didUpdateNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshMoveRow() }
            })
        }
        Task { await loadDevices() }
        Task { await loadLookups() }
        refreshMoveRow()
    }

    #if DEBUG
    private func pose() {
        devices = .loaded(ServerPose.devices)
        lookups = .loaded(ServerPose.lookups)
        moveRow = .offer(songs: ServerPose.offer.songs, bytes: ServerPose.offer.bytes)
        onChange?()
    }
    #endif

    var moveTitle: String {
        ServerMoveCopy.rowTitle(server: name)
    }

    var moveValue: String {
        switch moveRow {
        case .hidden: ""
        case .offer(let songs, let bytes): ServerMoveCopy.rowValue(songs: songs, bytes: bytes)
        case .moving(let done, let total): ServerMoveCopy.progress(done: done, total: total)
        }
    }

    /// Works the row out again: the move's progress while one runs, otherwise what a move would do now, hidden when the
    /// server holds none of the songs here or this device cannot move them.
    func refreshMoveRow() {
        if case .moving(let done, let total) = ServerMoveService.shared.phase(for: serverID) {
            moveRefresh?.cancel()
            set(moveRow: .moving(done: done, total: total))
            return
        }
        moveRefresh?.cancel()
        let serverID = serverID
        moveRefresh = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            let offer = await ServerMoveService.shared.quietOffer(serverID: serverID)
            guard !Task.isCancelled else { return }
            self?.set(moveRow: offer.map { .offer(songs: $0.songs, bytes: $0.bytes) } ?? .hidden)
        }
    }

    private func set(moveRow row: MoveRow) {
        guard row != moveRow else { return }
        moveRow = row
        onChange?()
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        moveRefresh?.cancel()
        lookupsRefresh?.cancel()
    }

    func loadDevices() async {
        do {
            let listed = try await engine.devices()
            devices = .loaded(listed.map(row(for:)))
            FlaccyServerStatusStore.shared.noteDevices(count: listed.count)
        } catch {
            devices = .failed(Self.devicesFailure(error, server: name))
        }
        onChange?()
    }

    func setLibraryShown(_ shown: Bool) async throws {
        try await RemoteLibraryVisibility.setShown(shown, serverID: serverID)
        onChange?()
    }

    /// Turns syncing on or off. Without Pro the switch is a door to the paywall and nothing changes.
    func setSyncOn(_ on: Bool) async {
        guard isPro else {
            onProRequested?()
            return
        }
        await engine.setPaused(!on)
        onChange?()
    }

    func rename(device: DeviceRow, to newName: String) async throws {
        try await engine.renameDevice(id: device.id, name: newName)
        await loadDevices()
    }

    func remove(device: DeviceRow) async throws {
        try await engine.removeDevice(id: device.id)
        await loadDevices()
    }

    /// Stops syncing with the server. The server, its data, this device's playlists and history, and the music in the library
    /// stay as they are.
    func disconnect() async throws {
        try await engine.disconnect()
        ServerMergeReporter.shared.cancel()
        FlaccyServerStatusStore.shared.forgetServer()
        MidgarLog.info("Disconnected from \(name)", category: .sync)
    }

    private func reloadRecord() {
        if let record = try? DatabaseManager.shared.fetchRemoteServer(id: serverID) {
            name = record.name
            address = Self.displayAddress(record.baseURL)
        }
        onChange?()
    }

    private func row(for device: ServerDevice) -> DeviceRow {
        DeviceRow(
            id: device.id, name: device.name, isCurrent: device.current,
            lastSeen: device.current ? nil : Self.lastSeen(device.lastSeenAt)
        )
    }

    nonisolated static func lastSeen(_ milliseconds: Int64?, now: Date = Date()) -> String {
        guard let milliseconds else { return String(localized: "Never seen") }
        let seen = Date(timeIntervalSince1970: Double(milliseconds) / 1000)
        if now.timeIntervalSince(seen) < 60 { return String(localized: "Active now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return String(localized: "Last seen \(formatter.localizedString(for: seen, relativeTo: now))")
    }

    nonisolated static func devicesFailure(_ error: any Error, server: String) -> String {
        if let failure = error as? ServerSyncError, failure.isUnreachable {
            return String(localized: "Can't reach \(server) to list its devices. Same Wi-Fi, or Tailscale on?")
        }
        return String(localized: "Couldn't list the devices on \(server). Pull down to try again.")
    }

    private static func displayAddress(_ baseURL: String) -> String {
        guard let url = URL(string: baseURL), let host = url.host(percentEncoded: false) else { return baseURL }
        return url.port.map { "\(host):\($0)" } ?? host
    }
}
