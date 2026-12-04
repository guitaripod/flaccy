#if canImport(UIKit)
import UIKit
#else
import Foundation
#endif

/// Glass chips and pills for the album/artist detail headers, matching the
/// app's Liquid Glass language with a Reduce Transparency fallback.
enum DetailChip {

#if canImport(UIKit)

    /// A rounded glass capsule label used for genre tags.
    static func genre(_ text: String) -> UIView {
        pill(text: text, systemImage: nil, accessibilityPrefix: String(localized: "Genre"))
    }

    /// A glass pill carrying an optional leading SF Symbol, sized for header
    /// metadata such as quality badges and genre tags.
    static func pill(text: String, systemImage: String?, accessibilityPrefix: String) -> UIView {
        let label = UILabel()
        label.text = text
        label.font = .scaled(.caption1, size: 12, weight: .semibold)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        label.setContentCompressionResistancePriority(.required, for: .horizontal)

        let content: UIView
        if let systemImage {
            let icon = UIImageView(
                image: UIImage(
                    systemName: systemImage,
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
                )
            )
            icon.tintColor = .white
            icon.contentMode = .center
            let row = UIStackView(arrangedSubviews: [icon, label])
            row.axis = .horizontal
            row.spacing = 4
            row.alignment = .center
            content = row
        } else {
            content = label
        }
        content.translatesAutoresizingMaskIntoConstraints = false

        let host = capsuleHost()
        let container = (host as? UIVisualEffectView)?.contentView ?? host
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            content.topAnchor.constraint(equalTo: container.topAnchor, constant: 6),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -6),
            host.heightAnchor.constraint(equalToConstant: 30),
        ])
        host.isAccessibilityElement = true
        host.accessibilityLabel = "\(accessibilityPrefix): \(text)"
        return host
    }

    private static func capsuleHost() -> UIView {
        if #available(iOS 26.0, *), !UIAccessibility.isReduceTransparencyEnabled {
            return LiquidGlass.view(cornerRadius: 15)
        }
        let solid = UIView()
        solid.backgroundColor = UIColor.white.withAlphaComponent(0.14)
        solid.layer.themedCornerRadius = 15
        solid.layer.cornerCurve = .continuous
        solid.clipsToBounds = true
        return solid
    }

    /// A horizontally scrolling row of chips built from the given strings, or a
    /// hidden empty view when there are none.
    static func chipsRow(_ chips: [String]) -> UIScrollView {
        let scroll = ChipsScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.clipsToBounds = true
        let stack = UIStackView(arrangedSubviews: chips.map { genre($0) })
        stack.axis = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = UIView()
        content.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        scroll.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            content.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            content.widthAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor),
        ])
        scroll.heightAnchor.constraint(equalToConstant: 30).isActive = true
        scroll.isHidden = chips.isEmpty
        return scroll
    }
#endif

    /// The album's peak lossless-first quality badge, derived from the track
    /// with the highest sample rate then bit depth, e.g. "FLAC · 24/96".
    static func albumQualitySummary(tracks: [Track]) -> String? {
        let best = tracks.max { lhs, rhs in
            (lhs.sampleRate ?? 0, lhs.bitDepth ?? 0) < (rhs.sampleRate ?? 0, rhs.bitDepth ?? 0)
        }
        return best?.qualityBadge
    }
}

#if canImport(UIKit)
/// A row of chips that opens on its first chip in every language. A scroll view opens at its left end, which in
/// Arabic or Hebrew is the far end of the row, so the first layout that has the chips moves it to the right end.
private final class ChipsScrollView: UIScrollView {

    private var hasOpened = false

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !hasOpened, contentSize.width > 0, bounds.width > 0 else { return }
        hasOpened = true
        guard effectiveUserInterfaceLayoutDirection == .rightToLeft else { return }
        contentOffset.x = max(0, contentSize.width - bounds.width)
    }
}
#endif

/// How often an album was played, counted from the local listening history so
/// it works offline and includes plays from every app and device Last.fm saw.
nonisolated enum AlbumListenCount {

    static func count(for album: Album) async -> Int {
        await count(albumTitle: album.title, songs: album.tracks.map { (title: $0.title, artist: $0.artist) })
    }

    @concurrent
    private static func count(albumTitle: String, songs: [(title: String, artist: String)]) async -> Int {
        (try? DatabaseManager.shared.albumListenCount(albumTitle: albumTitle, songs: songs)) ?? 0
    }
}

/// Process-lifetime in-memory memoization for Last.fm detail enrichment so
/// revisiting an album or artist within a session never re-hits the network.
actor DetailEnrichmentCache {

    static let shared = DetailEnrichmentCache()

    private var artistTags: [String: [String]] = [:]
    private var popularTracks: [String: [(name: String, playCount: Int, rank: Int)]] = [:]
    private var similarAlbums: [String: [Album]] = [:]

    /// Nonisolated mirror of the memoized values so callers can synchronously
    /// tell whether data is already available and skip a gratuitous fade.
    private let sync = SyncCache()

    nonisolated func cachedTopTags(artist: String) -> [String]? {
        sync.tags(forArtist: artist.lowercased())
    }

    func topTags(artist: String) async -> [String] {
        let key = artist.lowercased()
        if let cached = artistTags[key] { return cached }
        let tags = Array(await LastFMService.shared.fetchArtistTopTags(artist: artist).prefix(6))
        artistTags[key] = tags
        sync.setTags(tags, forArtist: key)
        return tags
    }

    func topTracks(artist: String, limit: Int) async -> [(name: String, playCount: Int, rank: Int)] {
        let key = artist.lowercased()
        if let cached = popularTracks[key] { return cached }
        let tracks = await LastFMService.shared.fetchArtistTopTracks(artist: artist, limit: limit)
        popularTracks[key] = tracks
        return tracks
    }

    #if DEBUG
    func seedDemo(
        tags: [String: [String]],
        popular: [String: [(name: String, playCount: Int, rank: Int)]],
        similar: [String: [Album]]
    ) {
        for (key, value) in tags {
            artistTags[key] = value
            sync.setTags(value, forArtist: key)
        }
        popularTracks.merge(popular) { _, new in new }
        similarAlbums.merge(similar) { _, new in new }
    }
    #endif

    func similarInLibrary(artist: String) async -> [Album] {
        let key = artist.lowercased()
        if let cached = similarAlbums[key] { return cached }
        let albums = await SimilarArtistService.shared.similarInLibrary(toArtist: artist)
        similarAlbums[key] = albums
        return albums
    }
}

/// The synchronous mirror of the cache's values. Every read and write of its dictionary happens under `lock`,
/// so any thread may use it.
private nonisolated final class SyncCache: @unchecked Sendable {
    private let lock = NSLock()
    private var artistTags: [String: [String]] = [:]

    func tags(forArtist key: String) -> [String]? {
        lock.lock(); defer { lock.unlock() }
        return artistTags[key]
    }

    func setTags(_ tags: [String], forArtist key: String) {
        lock.lock(); defer { lock.unlock() }
        artistTags[key] = tags
    }
}
