import FlaccyCore
import Foundation
import MidgarCore

/// The folders of files Flaccy can fetch or make again, each held to an age and a size, and the sweep that keeps them so
/// for as long as the app runs. Songs kept from a server have a size of their own, which the person sets, and are swept
/// along with the rest.
nonisolated enum DiskCaches {

    private static let megabyte: Int64 = 1_000_000
    private static let firstSweep: Duration = .seconds(5)
    private static let betweenSweeps: Duration = .seconds(6 * 60 * 60)

    /// Pictures shown from the internet: artists, charts, suggestions.
    static let images = CacheFolder(caches("flaccy-images"), maxDays: 90, maxBytes: 100 * megabyte)

    /// What MusicBrainz and Wikipedia say about artists.
    static let artistProfiles = CacheFolder(caches("ArtistProfiles"), maxDays: 180, maxBytes: 50 * megabyte)

    /// Discover's catalogue, feed and charts, and the details of the albums looked at.
    static let discover = CacheFolder(caches("Discover"), maxDays: 60, maxBytes: 80 * megabyte)

    /// The covers of albums Discover shows.
    static let discoverCovers = CacheFolder(caches("DiscoverCovers"), maxDays: 60, maxBytes: 200 * megabyte)

    /// Charts, playlists and lyric videos written out to be shared.
    static let sharedFiles = CacheFolder(temporary("FlaccyShare"), maxDays: 7, maxBytes: 500 * megabyte)
    static let lyricShares = CacheFolder(temporary("LyricShare"), maxDays: 7, maxBytes: 500 * megabyte)

    /// Sweeps every folder shortly after the launch and four times a day from then on.
    static func keepTidy() {
        Task.detached(priority: .background) {
            try? await Task.sleep(for: firstSweep)
            while !Task.isCancelled {
                [images, artistProfiles, discover, discoverCovers, sharedFiles, lyricShares].forEach(sweep)
                await RemoteStreamCache.shared.evictIfNeeded()
                try? await Task.sleep(for: betweenSweeps)
            }
        }
    }

    private static func sweep(_ folder: CacheFolder) {
        let pruned = folder.prune()
        guard pruned.files > 0 else { return }
        MidgarLog.info("Removed \(pruned.files) old files (\(pruned.bytes) bytes) from \(folder.url.lastPathComponent)", category: .content)
    }

    private static func caches(_ name: String) -> URL {
        URL.cachesDirectory.appending(path: name, directoryHint: .isDirectory)
    }

    private static func temporary(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
    }
}
