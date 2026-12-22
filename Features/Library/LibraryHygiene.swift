import Foundation
import FlaccyCore

nonisolated extension LibraryHygiene {

    static func duplicateKey(_ track: Track) -> String {
        [
            artistKey(track.artist),
            consolidationBaseTitle(track.albumTitle),
            String(track.trackNumber),
            normalize(track.title),
        ].joined(separator: "\u{0}")
    }

    static func qualityRank(_ track: Track) -> (Int, Int, Int, Int, Int) {
        let size = (try? track.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return (isLossless(track.codec) ? 1 : 0, track.bitDepth ?? 0, track.sampleRate ?? 0, track.channels ?? 0, size)
    }

    struct DuplicateGroup: Sendable {
        let keeper: Track
        let losers: [Track]
    }

    /// Groups tracks that share artist + edition-normalized album + track number
    /// + title, then splits each group into runs whose durations cluster within
    /// ±2 s so two genuinely different songs sharing a title/track number are not
    /// fused. Only runs of 2+ survive; the highest-quality copy is the keeper.
    static func duplicateGroups(_ tracks: [Track]) -> [DuplicateGroup] {
        var byKey: [String: [Track]] = [:]
        for track in tracks {
            byKey[duplicateKey(track), default: []].append(track)
        }
        var groups: [DuplicateGroup] = []
        for members in byKey.values where members.count >= 2 {
            let sorted = members.sorted { $0.duration < $1.duration }
            var cluster: [Track] = []
            var previous: TimeInterval?
            for track in sorted {
                if let previous, track.duration - previous > 2.0, cluster.count >= 2 {
                    groups.append(makeGroup(cluster))
                    cluster = []
                } else if let previous, track.duration - previous > 2.0 {
                    cluster = []
                }
                cluster.append(track)
                previous = track.duration
            }
            if cluster.count >= 2 {
                groups.append(makeGroup(cluster))
            }
        }
        return groups
    }

    private static func makeGroup(_ members: [Track]) -> DuplicateGroup {
        let ranked = members.sorted { lhs, rhs in
            let lRank = qualityRank(lhs), rRank = qualityRank(rhs)
            if lRank != rRank { return lRank > rRank }
            let lID = lhs.dbID ?? Int64.max, rID = rhs.dbID ?? Int64.max
            if lID != rID { return lID < rID }
            return lhs.fileURL.path < rhs.fileURL.path
        }
        return DuplicateGroup(keeper: ranked[0], losers: Array(ranked.dropFirst()))
    }

    // MARK: Duplicate songs across albums

    /// What marks a bracketed or dashed title suffix as the same recording
    /// re-released. Live, acoustic, demo, instrumental and remix are left out
    /// on purpose: those are different recordings of the song.
    static let songEditionKeywords: Set<String> = [
        "remaster", "remastered", "remasters", "mono", "stereo", "explicit", "clean",
        "deluxe", "edition", "bonus", "reissue", "reissued", "expanded", "anniversary",
        "feat", "featuring", "ft.",
    ]

    /// Copies of one song whose lengths differ by more than this are treated as
    /// different recordings even when title and artist agree.
    static let songDurationTolerance: TimeInterval = 3.0

    /// The identity of a song regardless of the release it sits on: the lead
    /// artist and the title with re-release decoration removed.
    static func songKey(title: String, artist: String) -> String {
        artistKey(artist) + "\u{0}" + baseTitle(title, keywords: songEditionKeywords)
    }

    struct DuplicateSongs: Sendable {
        let tracks: [Track]
        let copies: [URL: [Track]]
    }

    /// Copies tagged with different artists count as one song only when they sit on the same album at the same
    /// track number and last within this many seconds of each other, as a transcode of the same file does.
    static let otherArtistDurationTolerance: TimeInterval = 1.0

    /// The identity of a recording on its release regardless of who it is credited to: the album and the title with
    /// re-release decoration removed. With the track number it tells "Various Artists" and the real performer of one
    /// song on one compilation apart from two different songs.
    static func recordingKey(title: String, album: String) -> String {
        consolidationBaseTitle(album) + "\u{0}" + baseTitle(title, keywords: songEditionKeywords)
    }

    /// Keeps one copy of every song in `tracks` and reports the copies it hid.
    /// Same song means the same `songKey` with lengths that chain together
    /// within `songDurationTolerance`, or the same album, track number and
    /// title under another artist credit with lengths within
    /// `otherArtistDurationTolerance`. The keeper is the copy `prefers` ranks
    /// highest (the one the person loved or plays), then the highest fidelity,
    /// then the oldest row. The original order is preserved.
    static func collapsingDuplicateSongs(
        _ tracks: [Track],
        prefers rank: (Track) -> Int = { _ in 0 }
    ) -> DuplicateSongs {
        var groups = DuplicateGrouping(count: tracks.count)
        var bySong: [String: [Int]] = [:]
        var byRecording: [String: [Int]] = [:]
        for (index, track) in tracks.enumerated() where !track.title.isEmpty {
            bySong[SpellingMemo.songKeys.key(title: track.title, artist: track.artist), default: []].append(index)
            guard track.trackNumber > 0 else { continue }
            let recording = SpellingMemo.recordingKeys.key(title: track.title, artist: track.albumTitle)
            byRecording[recording + "\u{0}" + String(track.trackNumber), default: []].append(index)
        }
        groups.chain(bySong.values, durations: tracks.map(\.duration), tolerance: songDurationTolerance)
        groups.chain(byRecording.values, durations: tracks.map(\.duration), tolerance: otherArtistDurationTolerance)
        var hidden = Set<URL>()
        var copies: [URL: [Track]] = [:]
        for members in groups.clusters() {
            let ranked = members.map { tracks[$0] }.sorted { lhs, rhs in
                let lRank = rank(lhs), rRank = rank(rhs)
                if lRank != rRank { return lRank > rRank }
                let lQuality = trackQualityScalar(lhs), rQuality = trackQualityScalar(rhs)
                if lQuality != rQuality { return lQuality > rQuality }
                let lID = lhs.dbID ?? Int64.max, rID = rhs.dbID ?? Int64.max
                if lID != rID { return lID < rID }
                return lhs.fileURL.path < rhs.fileURL.path
            }
            copies[ranked[0].fileURL] = Array(ranked.dropFirst())
            for loser in ranked.dropFirst() { hidden.insert(loser.fileURL) }
        }
        guard !hidden.isEmpty else { return DuplicateSongs(tracks: tracks, copies: [:]) }
        return DuplicateSongs(tracks: tracks.filter { !hidden.contains($0.fileURL) }, copies: copies)
    }

    // MARK: Album-variation consolidation

    struct ConsolidationGroup: Sendable {
        let canonicalTitle: String
        let canonicalArtist: String
        let variants: [AlbumVariant]
        /// What the variants' songs are stored under, which is how a merge finds their rows.
        let storedAs: [StoredRelease]
        var albumCount: Int { variants.count + 1 }

        /// A title, performer and release credit that songs share.
        struct StoredRelease: Sendable, Hashable {
            let title: String
            let performer: String
            let credit: String
        }

        /// The rewrites that file the variants' songs under the canonical album. A performer spelled unlike its artist by
        /// case or punctuation alone takes the artist's spelling; anyone else stays the song's own performer.
        var retitles: [AlbumRetitle] {
            let artist = normalize(canonicalArtist)
            return storedAs.map { stored in
                AlbumRetitle(
                    fromTitle: stored.title,
                    fromArtist: stored.performer,
                    fromCredit: stored.credit,
                    toTitle: canonicalTitle,
                    toArtist: normalize(stored.performer) == artist ? canonicalArtist : stored.performer
                )
            }
        }
    }

    /// Groups albums by artist + edition-normalized base title (exact equality,
    /// so "Greatest Hits Vol. 1" and "Vol. 2" stay separate) and picks the
    /// superset variant (most tracks, then shortest raw title, then most lossless
    /// tracks) as the canonical album the others fold into.
    static func consolidationGroups(_ albums: [Album]) -> [ConsolidationGroup] {
        var byKey: [String: [Album]] = [:]
        for album in albums {
            byKey[consolidationKey(title: album.title, artist: album.artist), default: []].append(album)
        }
        var groups: [ConsolidationGroup] = []
        for variants in byKey.values where Set(variants.map(\.title)).count >= 2 {
            guard let canonical = variants.max(by: { lhs, rhs in
                (lhs.tracks.count, -lhs.title.count, aggregateQuality(lhs))
                    < (rhs.tracks.count, -rhs.title.count, aggregateQuality(rhs))
            }) else { continue }
            var seen = Set<String>()
            let others = variants
                .filter { $0.title != canonical.title }
                .filter { seen.insert($0.title).inserted }
                .map { AlbumVariant(title: $0.title, artist: $0.artist) }
            var stored = Set<ConsolidationGroup.StoredRelease>()
            let storedAs = variants
                .filter { $0.title != canonical.title }
                .flatMap { album in
                    album.tracks.map { ConsolidationGroup.StoredRelease(title: album.title, performer: $0.artist, credit: $0.credit) }
                }
                .filter { stored.insert($0).inserted }
            groups.append(ConsolidationGroup(
                canonicalTitle: canonical.title,
                canonicalArtist: canonical.artist,
                variants: others,
                storedAs: storedAs
            ))
        }
        return groups
    }

    private static func aggregateQuality(_ album: Album) -> Int {
        album.tracks.reduce(0) { total, track in
            total + trackQualityScalar(track)
        }
    }

    static func trackQualityScalar(_ track: Track) -> Int {
        (isLossless(track.codec) ? 1_000_000_000 : 0)
            + (track.bitDepth ?? 0) * 1_000_000
            + (track.sampleRate ?? 0)
    }

    /// Fuses editions of the same release into one display album: the canonical
    /// title/artist, the union of every variant's tracks deduplicated by
    /// `duplicateKey` keeping the highest-fidelity copy, and the richest
    /// available metadata. Every song takes the canonical album title and keeps
    /// its own performer. Mirrors Linux `hygiene::consolidate_albums`.
    static func consolidateAlbums(_ albums: [Album]) -> [Album] {
        var order: [String] = []
        var byKey: [String: [Album]] = [:]
        for album in albums {
            let key = consolidationKey(title: album.title, artist: album.artist)
            if byKey[key] == nil { order.append(key) }
            byKey[key, default: []].append(album)
        }
        return order.compactMap { key in
            guard let group = byKey[key] else { return nil }
            if group.count == 1 { return group[0] }
            return mergeAlbumGroup(group)
        }
    }

    /// Folds albums that show the same title and artist into one that keeps every track, so an
    /// `Album.id` names one album.
    ///
    /// Groups are keyed by the lead of the release credit while an album shows that credit without
    /// its guests, so with editions grouping off two groups can look identical: "Lil Nas X" and
    /// "Lil Nas X feat. Cardi B" are cut at different words and shown under the same name. Home,
    /// Search and the artist page key their lists by `Album.id`, and UIKit raises an exception for
    /// a list that holds one identifier twice.
    static func mergeSameNamedAlbums(_ albums: [Album]) -> [Album] {
        var order: [String] = []
        var byID: [String: [Album]] = [:]
        for album in albums {
            if byID[album.id] == nil { order.append(album.id) }
            byID[album.id, default: []].append(album)
        }
        guard order.count < albums.count else { return albums }
        return order.compactMap { id in
            guard let group = byID[id], let first = group.first else { return nil }
            guard group.count > 1 else { return first }
            let tracks = TrackOrdering.ordered(
                group.flatMap(\.tracks),
                number: { $0.trackNumber },
                path: { LibraryPaths.relativePath(of: $0.fileURL) },
                title: { $0.title },
                disc: { $0.discNumber }
            )
            return Album(
                title: first.title,
                artist: first.artist,
                artwork: group.lazy.compactMap(\.artwork).first,
                tracks: tracks,
                year: group.lazy.compactMap(\.year).first { !$0.isEmpty },
                genre: group.lazy.compactMap(\.genre).first { !$0.isEmpty }
            )
        }
    }

    private static func mergeAlbumGroup(_ group: [Album]) -> Album {
        let canonical = group.max { lhs, rhs in
            (lhs.tracks.count, -lhs.title.count, aggregateQuality(lhs))
                < (rhs.tracks.count, -rhs.title.count, aggregateQuality(rhs))
        } ?? group[0]
        let title = canonical.title
        let artist = canonical.artist
        let year = canonical.year.flatMap { $0.isEmpty ? nil : $0 }
            ?? group.lazy.compactMap(\.year).first { !$0.isEmpty }
        let genre = canonical.genre.flatMap { $0.isEmpty ? nil : $0 }
            ?? group.lazy.compactMap(\.genre).first { !$0.isEmpty }

        var order: [String] = []
        var best: [String: Track] = [:]
        for album in group {
            for track in album.tracks {
                let key = duplicateKey(track)
                if let existing = best[key] {
                    if trackQualityScalar(track) > trackQualityScalar(existing) {
                        best[key] = track
                    } else if trackQualityScalar(track) == trackQualityScalar(existing) {
                        let lID = track.dbID ?? Int64.max
                        let rID = existing.dbID ?? Int64.max
                        if lID < rID || (lID == rID && track.fileURL.path < existing.fileURL.path) {
                            best[key] = track
                        }
                    }
                } else {
                    order.append(key)
                    best[key] = track
                }
            }
        }
        let merged = order.compactMap { key -> Track? in
            guard let track = best[key] else { return nil }
            return track.relabeled(albumTitle: title)
        }
        let tracks = TrackOrdering.ordered(
            merged,
            number: { $0.trackNumber },
            path: { LibraryPaths.relativePath(of: $0.fileURL) },
            title: { $0.title },
            disc: { $0.discNumber }
        )
        return Album(
            title: title,
            artist: artist,
            artwork: canonical.artwork,
            tracks: tracks,
            year: year,
            genre: genre
        )
    }
}

/// Joins the copies of a song found by any of the duplicate rules into one cluster, so a phone file that matches a
/// server song by artist and title and another copy by album and track number all stand behind one keeper.
nonisolated struct DuplicateGrouping {

    private var parent: [Int]
    private var joined = Set<Int>()

    init(count: Int) {
        parent = Array(0..<count)
    }

    /// Joins, within each group, the songs whose lengths follow each other within `tolerance`.
    mutating func chain<Groups: Sequence>(_ groups: Groups, durations: [TimeInterval], tolerance: TimeInterval)
    where Groups.Element == [Int] {
        for members in groups where members.count >= 2 {
            let sorted = members.sorted { durations[$0] < durations[$1] }
            for (previous, next) in zip(sorted, sorted.dropFirst()) where durations[next] - durations[previous] <= tolerance {
                join(previous, next)
            }
        }
    }

    /// The groups of two or more songs, each listed by index.
    mutating func clusters() -> [[Int]] {
        var byRoot: [Int: [Int]] = [:]
        for index in joined {
            byRoot[root(index), default: []].append(index)
        }
        return byRoot.values.filter { $0.count >= 2 }.map { $0.sorted() }
    }

    private mutating func join(_ a: Int, _ b: Int) {
        joined.insert(a)
        joined.insert(b)
        let rootA = root(a), rootB = root(b)
        guard rootA != rootB else { return }
        parent[max(rootA, rootB)] = min(rootA, rootB)
    }

    private mutating func root(_ index: Int) -> Int {
        var current = index
        while parent[current] != current {
            parent[current] = parent[parent[current]]
            current = parent[current]
        }
        return current
    }
}
