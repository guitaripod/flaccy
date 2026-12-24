import FlaccyCore
import FlaccyEngine
import Foundation

/// The words the screens for remote libraries share on iPhone and Mac, so a server reads the
/// same everywhere: how many songs it holds, when it last synced, what a download is doing.
nonisolated enum RemoteCopy {

    static var explainer: String {
        String(localized: "Play a library from your own music server, such as Navidrome or Flaccy Server. Its songs join your library next to the ones on this device.")
    }

    static func songs(_ count: Int) -> String {
        String(localized: "\(count) songs")
    }

    /// "Synced 5 min ago", "Syncing…", the reason the last sync failed, or "Not synced yet".
    static func syncLine(for server: RemoteServerRow, now: Date = Date()) -> String {
        if server.isSyncing { return String(localized: "Syncing\u{2026}") }
        if let failure = server.lastFailure { return failure }
        guard let synced = server.lastSyncedAt else { return String(localized: "Not synced yet") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        let relative = formatter.localizedString(for: synced, relativeTo: now)
        return String(localized: "Synced \(relative)")
    }

    static func detail(for server: RemoteServerRow, now: Date = Date()) -> String {
        [server.address, songs(server.songCount), syncLine(for: server, now: now)].joinedByDots()
    }

    static func removalMessage(songCount: Int) -> String {
        String(localized: "This removes \(songCount) songs from your library and any playlists, and deletes the copies cached or downloaded on this device. The server itself is not changed.")
    }

    static func removed(name: String, songCount: Int) -> String {
        String(localized: "Removed \u{201C}\(name)\u{201D} and \(songCount) songs from your library.")
    }

    static func cacheUsage(cached: Int64, downloaded: Int64) -> String {
        let cachedText = byteText(cached)
        let downloadedText = byteText(downloaded)
        return String(localized: "In use: \(cachedText) cached, \(downloadedText) downloaded")
    }

    static func cacheLimit(gigabytes: Int) -> String {
        String(localized: "\(gigabytes) GB")
    }

    static func cacheCleared(bytes: Int64) -> String {
        String(localized: "Cleared \(byteText(bytes)) of cached songs. Downloads were not touched.")
    }

    static var downloadQualityTitle: String {
        String(localized: "Download Quality")
    }

    static func downloadQualityName(_ quality: RemoteDownloadQuality) -> String {
        switch quality {
        case .original: String(localized: "Original File")
        case .aac256: String(localized: "AAC 256 kbps")
        case .aac128: String(localized: "AAC 128 kbps")
        }
    }

    static func downloadQualityDetail(_ quality: RemoteDownloadQuality) -> String {
        switch quality {
        case .original: String(localized: "Exactly as on the server")
        case .aac256: String(localized: "What AirPods receive, about 2 MB a minute")
        case .aac128: String(localized: "About 1 MB a minute")
        }
    }

    static var downloadQualityFooter: String {
        String(localized: "Download Quality applies to songs you download from now on. A server that can\u{2019}t convert sends the original file.")
    }

    static var cacheFooter: String {
        String(localized: "Streamed songs stay here for replay. Downloads don\u{2019}t count toward the limit.")
    }

    static func syncHeadline(for progress: RemoteSyncProgress) -> String {
        progress.isFirstSync
            ? String(localized: "Adding \(progress.serverName)")
            : String(localized: "Syncing \(progress.serverName)")
    }

    static func syncDetail(for progress: RemoteSyncProgress) -> String {
        guard let total = progress.songTotal, total >= progress.songsRead else { return songs(progress.songsRead) }
        return String(localized: "\(progress.songsRead) of \(total) songs")
    }

    static func syncAccessibilityValue(for progress: RemoteSyncProgress) -> String {
        let headline = syncHeadline(for: progress)
        let detail = syncDetail(for: progress)
        return String(localized: "\(headline), \(detail)")
    }

    static func downloading(_ count: Int) -> String {
        String(localized: "Downloading \(count) songs")
    }

    static func downloading(done: Int, of total: Int) -> String {
        String(localized: "Downloading \(done) of \(total) songs")
    }

    static func downloaded(_ count: Int) -> String {
        String(localized: "Downloaded \(count) songs.")
    }

    static func downloadFailed(done: Int, total: Int, reason: String) -> String {
        if total == 1 { return reason }
        return String(localized: "Downloaded \(done) of \(total) songs. \(reason)")
    }

    static func downloadsRemoved(_ count: Int) -> String {
        String(localized: "Removed \(count) songs from your downloads.")
    }

    /// Why a download was refused before it started: the number that decided it, and the thing the
    /// person can do about it.
    static func downloadsRefused(_ verdict: RemoteDownloadBudget.Verdict) -> String {
        switch verdict {
        case .fits:
            return ""
        case .overCap(let excess):
            return String(
                localized:
                    "That would take this device past its \(byteText(RemoteDownloadBudget.defaultCapBytes)) of downloads by \(byteText(excess)). Remove some downloads, or stream these instead."
            )
        case .underFloor(let shortfall):
            return String(
                localized:
                    "That would leave this device \(byteText(shortfall)) short of the free space it needs. Remove some downloads, or stream these instead."
            )
        }
    }

    static func downloadsRemoved(songs count: Int, bytes: Int64) -> String {
        String(localized: "Removed \(count) songs and freed \(byteText(bytes)).")
    }

    static var removeAllDownloads: String { String(localized: "Remove All Downloads") }

    static func downloadsFooter(_ usage: RemoteDownloads.Usage) -> String {
        String(
            localized:
                "\(usage.songs) songs downloaded, \(byteText(usage.bytes)). Downloads stay on this device until you remove them, and are kept outside the cache limit."
        )
    }

    static func downloadedAccessibility(_ label: String) -> String {
        String(localized: "\(label), Downloaded")
    }

    static var downloadedMarkLabel: String {
        String(localized: "Downloaded")
    }

    static func unavailable(title: String, server: String) -> String {
        String(localized: "\u{201C}\(title)\u{201D} isn\u{2019}t downloaded and \(server) can\u{2019}t be reached. Connect to the internet or Tailscale and try again.")
    }

    static func downloadSongs(_ count: Int) -> String { String(localized: "Download \(count) songs") }
    static func downloadSongsQuestion(_ count: Int) -> String { String(localized: "Download \(count) songs?") }
    static var pauseDownloads: String { String(localized: "Pause Downloads") }
    static var resumeDownloads: String { String(localized: "Resume Downloads") }
    static var stopDownloading: String { String(localized: "Stop Downloading") }
    static var downloadsPaused: String { String(localized: "Downloads paused") }

    static var downloadAction: String { String(localized: "Download") }
    static var removeDownloadAction: String { String(localized: "Remove Download") }

    static func byteText(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.size(bytes)
    }
}

/// What a Servers list needs of one server: its row and the live facts around it.
nonisolated struct RemoteServerRow: Sendable, Equatable, Hashable {
    let id: String
    let name: String
    let address: String
    let songCount: Int
    let lastSyncedAt: Date?
    let lastFailure: String?
    let isSyncing: Bool
    let flaccy: FlaccyServerRowModel?

    init(record: RemoteServerRecord, songCount: Int, flaccy: FlaccyServerRowModel? = nil) {
        self.flaccy = flaccy
        id = record.id
        name = record.name
        address = Self.displayAddress(record.baseURL)
        self.songCount = songCount
        lastSyncedAt = record.lastSyncedAt
        lastFailure = RemoteSyncStatus.shared.lastFailure(serverID: record.id)
        isSyncing = RemoteSyncStatus.shared.isSyncing(serverID: record.id)
    }

    private static func displayAddress(_ baseURL: String) -> String {
        guard let url = URL(string: baseURL), let host = url.host(percentEncoded: false) else { return baseURL }
        return url.port.map { "\(host):\($0)" } ?? host
    }
}
