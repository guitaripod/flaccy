import FlaccyCore
import FlaccyEngine
import Foundation

/// What the library's screens say while there is nothing in it, and why. It is worked out in one place, so Home, Albums and
/// Search never tell two stories about the same server.
@MainActor
enum TVLibraryState {

    struct Words {
        /// Nil while it is waiting for something, which turns a spinner.
        var symbol: String?
        var title: String
        var body: String?
        var actions: [TVStatusView.Action] = []
    }

    static let changes: [Notification.Name] = [
        Library.didUpdateNotification, Library.loadingStateChanged, TVServerKeeper.didChange, FlaccyServerStatusStore.didChange,
        RemoteSyncStatus.didChange, RemoteServers.didChange, SampleMusicService.progressDidChange,
    ]

    /// The words for an empty library, or nil when there is music.
    static func words() -> Words? {
        guard Library.shared.albums.isEmpty else { return nil }
        if let trouble = serverTrouble() { return trouble }
        if let progress = RemoteSyncStatus.shared.current { return reading(progress) }
        if SampleMusicService.shared.isDownloading {
            return Words(symbol: nil, title: String(localized: "Downloading the sample album…"), body: SampleMusicService.shared.progressText)
        }
        guard Library.shared.hasSettledFirstLoad, !Library.shared.isLoading else {
            return Words(symbol: nil, title: LibraryLoadPhaseCopy.headline(for: .openingLibrary), body: nil)
        }
        guard TVServerKeeper.shared.hasServer else { return beginning }
        return emptyServer()
    }

    /// The waiting words for a page still reading its own copy, while the library itself is settled.
    static func waitingWords() -> Words {
        Words(symbol: nil, title: String(localized: "Loading…"), body: nil)
    }

    private static func serverTrouble() -> Words? {
        switch TVServerKeeper.shared.phase {
        case .idle:
            return nil
        case .restoring(let server):
            return Words(
                symbol: nil, title: String(localized: "Bringing your library back"),
                body: String(localized: "Apple TV cleared Flaccy’s storage to make room. Your music and playlists are safe on \(server).")
            )
        case .waiting(_, let failure):
            let copy = FailureCopy(failure)
            return Words(symbol: "wifi.exclamationmark", title: copy.title, body: copy.body, actions: [retry, anotherServer])
        case .removed(let server):
            return Words(
                symbol: "person.badge.key", title: TVServerCopy.removedTitle(server), body: TVServerCopy.removedBody, actions: [connect]
            )
        }
    }

    private static func reading(_ progress: RemoteSyncProgress) -> Words {
        Words(symbol: nil, title: TVServerCopy.readingTitle(progress.serverName), body: TVServerCopy.readingLine(progress))
    }

    private static func emptyServer() -> Words {
        let name = TVServerKeeper.shared.serverName ?? String(localized: "Flaccy Server")
        let status = FlaccyServerStatusStore.shared.status
        guard let record = FlaccyServerLibrary.record() else {
            if case .unreachable = status { return away(name) }
            return Words(symbol: nil, title: TVServerCopy.readingTitle(name), body: nil, actions: [])
        }
        if case .deviceRemoved = status {
            return Words(symbol: "person.badge.key", title: TVServerCopy.removedTitle(name), body: TVServerCopy.removedBody, actions: [connect])
        }
        if status.needsPerson, status != .notPro {
            return Words(symbol: "exclamationmark.triangle", title: name, body: status.statusLine, actions: [retry])
        }
        if RemoteAvailability.shared.isUnreachable(serverID: record.id) { return away(name) }
        if let failure = RemoteSyncStatus.shared.lastFailure(serverID: record.id) {
            return Words(symbol: "wifi.exclamationmark", title: TVServerCopy.readingFailed(name), body: failure, actions: [retry])
        }
        return Words(
            symbol: "music.note.house", title: String(localized: "No music on \(name) yet"),
            body: String(localized: "Add music to the folder \(name) shares. It shows up here by itself."), actions: [retry]
        )
    }

    private static func away(_ name: String) -> Words {
        let copy = FailureCopy(.unreachable(server: name))
        return Words(symbol: "wifi.exclamationmark", title: copy.title, body: copy.body, actions: [retry, anotherServer])
    }

    private static var beginning: Words {
        Words(
            symbol: "music.note.house", title: HomeCopy.getStartedTitle, body: TVServerCopy.pitch,
            actions: [connect, .init(title: HomeCopy.playSampleAlbum, symbol: "play.fill") { TVSample.start() }]
        )
    }

    private static var retry: TVStatusView.Action {
        .init(title: String(localized: "Try Again"), symbol: "arrow.clockwise") { TVServerKeeper.shared.lookAgain() }
    }

    private static var connect: TVStatusView.Action {
        .init(title: TVServerCopy.connect, symbol: "server.rack") { TVRouter.shared.openConnect() }
    }

    private static var anotherServer: TVStatusView.Action {
        .init(title: TVServerCopy.connect, symbol: "server.rack") { TVRouter.shared.openConnect() }
    }
}

/// What the TV says about its server.
@MainActor
enum TVServerCopy {

    static var connect: String { String(localized: "Connect to Flaccy Server") }

    static var pitch: String {
        String(localized: "Play the music on your own computer here, lossless, at home or over Tailscale. Flaccy Server makes it happen, and it’s free.")
    }

    static func removedTitle(_ server: String) -> String {
        String(localized: "\(server) no longer knows this Apple TV")
    }

    static var removedBody: String {
        String(localized: "It was removed from the server’s devices. Connect again to bring your music back.")
    }

    static func leaving(_ server: String) -> String {
        String(localized: "Your music and playlists leave this Apple TV. \(server) keeps everything.")
    }

    static func readingTitle(_ server: String) -> String {
        String(localized: "Reading your music on \(server)")
    }

    static func readingFailed(_ server: String) -> String {
        String(localized: "Couldn’t read your music on \(server)")
    }

    /// Under a song that is asked for and does not come.
    static func waitingLine(_ server: String, isAway: Bool) -> String {
        isAway
            ? String(localized: "\(server) isn’t answering. The music goes on as soon as it does.")
            : String(localized: "Waiting for \(server)…")
    }

    static func readingLine(_ progress: RemoteSyncProgress) -> String {
        guard let total = progress.songTotal, total > 0 else {
            return progress.songsRead > 0 ? HomeCopy.songCount(progress.songsRead) : String(localized: "Contacting server…")
        }
        return String(localized: "\(min(progress.songsRead, total)) of \(total) songs")
    }
}

/// The free sample album, started from the welcome or from an empty library.
@MainActor
enum TVSample {

    /// Downloads it and opens the player as soon as its first song plays.
    static func start() {
        let service = SampleMusicService.shared
        guard !service.isDownloading else { return }
        TVRouter.shared.enterLibrary()
        TVRouter.shared.toast(String(localized: "The first song plays in a moment"))
        let opening = Task {
            for await _ in NotificationCenter.default.notifications(named: AudioPlayer.trackDidChange).map({ _ in }) {
                guard let track = AudioPlayer.shared.currentTrack, SampleMusicService.isSample(track.fileURL) else { continue }
                TVRouter.shared.openPlayer()
                return
            }
        }
        Task {
            let isComplete = await service.downloadSamples()
            opening.cancel()
            if !isComplete { sayWhatStopped(service.interruption) }
        }
    }

    private static func sayWhatStopped(_ interruption: SampleMusicService.Interruption?) {
        let isUnreachable = interruption == .unreachable
        TVRouter.shared.toast(
            isUnreachable
                ? String(localized: "Couldn't reach the sample music server — check your connection")
                : String(localized: "The download was interrupted. Try again."),
            style: .error
        )
        if isUnreachable, Library.shared.albums.isEmpty, !TVServerKeeper.shared.hasServer { TVRouter.shared.leaveLibrary() }
    }
}
