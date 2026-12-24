import Combine
import FlaccyCore
import Foundation

/// What a song's row shows after its title about the song's own download.
nonisolated enum RemoteDownloadMark: Equatable, Sendable {
    case waiting
    case downloading
    case downloaded

    var symbol: String {
        switch self {
        case .waiting: "circle.dotted"
        case .downloading: "arrow.down.circle"
        case .downloaded: "arrow.down.circle.fill"
        }
    }
}

extension Track {

    /// Nil for a song in the library folder, and for one on a server that nobody asked to keep.
    @MainActor
    var downloadMark: RemoteDownloadMark? {
        guard let path = remoteSong?.path else { return nil }
        if RemoteAvailability.shared.isDownloaded(path: path) { return .downloaded }
        let queue = RemoteDownloadQueue.shared
        if queue.isFetching(path) { return .downloading }
        return queue.contains(path) ? .waiting : nil
    }
}

extension RemoteDownloadQueue {

    /// Sends when the marks of songs may have changed, at most twice a second however fast songs arrive.
    static var marksDidChange: AnyPublisher<Void, Never> {
        NotificationCenter.default.publisher(for: RemoteAvailability.didChange)
            .merge(with: NotificationCenter.default.publisher(for: didChange))
            .map { _ in }
            .throttle(for: .milliseconds(500), scheduler: DispatchQueue.main, latest: true)
            .eraseToAnyPublisher()
    }
}

/// What the Download button beside a list of songs offers, or says about the songs already on their way.
nonisolated enum RemoteDownloadOffer: Equatable, Sendable {
    case nothing
    case download(missing: Int)
    case downloading(done: Int, total: Int)
    case paused(done: Int, total: Int)
    case waitingForConnection(done: Int, total: Int)
    case stuck(reason: String, done: Int, total: Int)
    case downloaded(total: Int)

    /// The songs of these paths that are neither here nor on their way are counted off the main thread, since the
    /// list may be the whole library.
    @MainActor
    static func of(_ paths: [String]) async -> RemoteDownloadOffer {
        guard !paths.isEmpty else { return .nothing }
        let queue = RemoteDownloadQueue.shared
        let ledger = queue.ledger
        let progress = await Task.detached(priority: .userInitiated) {
            let missing = RemoteAvailability.shared.notDownloaded(of: paths)
            let queued = ledger.isEmpty ? 0 : missing.count(where: ledger.contains)
            return RemoteDownloadProgress.of(total: paths.count, downloaded: paths.count - missing.count, queued: queued)
        }.value
        return RemoteDownloadOffer(progress, standing: queue.standing)
    }

    init(_ progress: RemoteDownloadProgress, standing: RemoteDownloadQueue.Standing) {
        switch progress {
        case .nothingToDownload: self = .nothing
        case .available(let missing): self = .download(missing: missing)
        case .complete(let total): self = .downloaded(total: total)
        case .running(let done, let total):
            switch standing {
            case .idle, .downloading: self = .downloading(done: done, total: total)
            case .paused: self = .paused(done: done, total: total)
            case .waitingForConnection: self = .waitingForConnection(done: done, total: total)
            case .stuck(let reason): self = .stuck(reason: reason, done: done, total: total)
            }
        }
    }

    /// The words on the button, short enough to stand beside the source chips of a phone.
    var title: String {
        switch self {
        case .nothing: ""
        case .download(let missing): String(localized: "Download \(missing)")
        case .downloading(let done, let total), .paused(let done, let total), .waitingForConnection(let done, let total),
             .stuck(_, let done, let total):
            String(localized: "\(done) of \(total)")
        case .downloaded: RemoteCopy.downloadedMarkLabel
        }
    }

    /// The symbol before the words, or nil where a ring shows how far the songs have got.
    var symbol: String? {
        switch self {
        case .nothing, .downloading: nil
        case .download: "arrow.down.circle"
        case .paused: "pause.circle"
        case .waitingForConnection: "wifi.exclamationmark"
        case .stuck: "exclamationmark.circle"
        case .downloaded: "checkmark.circle.fill"
        }
    }

    /// What a screen reader calls the button.
    var spokenLabel: String {
        switch self {
        case .nothing: ""
        case .download(let missing): RemoteCopy.downloadSongs(missing)
        case .downloading: String(localized: "Downloading\u{2026}")
        case .paused: RemoteCopy.downloadsPaused
        case .waitingForConnection: String(localized: "Waiting for a connection")
        case .stuck(let reason, _, _): reason
        case .downloaded: RemoteCopy.downloadedMarkLabel
        }
    }

    /// How far the songs have got, spoken after the label.
    var spokenValue: String? {
        progress.map { String(localized: "\($0.done) of \($0.total)") }
    }

    var fraction: Double? {
        progress.map { $0.total > 0 ? Double($0.done) / Double($0.total) : 0 }
    }

    private var progress: (done: Int, total: Int)? {
        switch self {
        case .downloading(let done, let total), .paused(let done, let total), .waitingForConnection(let done, let total),
             .stuck(_, let done, let total):
            (done, total)
        case .nothing, .download, .downloaded:
            nil
        }
    }
}

/// What a download asks the person before it starts: nothing for an album at home, a yes for one that would take a
/// good part of the device or of a mobile data plan.
nonisolated struct RemoteDownloadQuestion: Equatable, Sendable {

    private static let manySongs = 100
    private static let manyBytes: Int64 = 1_073_741_824
    private static let manyMeteredBytes: Int64 = 100 * 1_048_576

    let songs: Int
    let bytes: Int64
    let quality: RemoteDownloadQuality
    let route: SampleDownloadPolicy.Confirmation?

    /// The songs of these paths that are not here yet, with what they are expected to take.
    static func about(_ paths: [String]) async -> (wanted: [String], question: RemoteDownloadQuestion) {
        async let route = SampleDownloadPolicy.currentConfirmation()
        let quality = RemoteStreamCache.downloadQuality
        let (wanted, bytes) = await Task.detached(priority: .userInitiated) {
            let wanted = RemoteAvailability.shared.notDownloaded(of: paths.filter(RemoteTrackPath.isRemote))
            return (wanted, RemoteDownloads.expectedBytes(of: wanted))
        }.value
        return (wanted, RemoteDownloadQuestion(songs: wanted.count, bytes: bytes, quality: quality, route: await route))
    }

    var needsAnswer: Bool {
        songs > Self.manySongs || bytes > Self.manyBytes || (route != nil && bytes > Self.manyMeteredBytes)
    }

    var title: String {
        switch route {
        case .cellular: String(localized: "Download over cellular?")
        case .lowDataMode: String(localized: "Download in Low Data Mode?")
        case nil: RemoteCopy.downloadSongsQuestion(songs)
        }
    }

    var message: String {
        let size = bytes > 0 ? RemoteCopy.byteText(bytes) : nil
        let count = route == nil ? nil : String(localized: "\(songs) songs")
        return [count, size, RemoteCopy.downloadQualityName(quality)].compactMap { $0 }.joinedByDots()
    }
}
