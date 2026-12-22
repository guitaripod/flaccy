import FlaccyCore
import Foundation

/// Builds radio-style track queues from the local library: seeded by an artist
/// or track (biased toward Last.fm-similar artists already in the library) or by
/// the user's most-played tracks. Pure and off-main; callers snapshot the
/// library pool on the main thread and hand it in.
nonisolated enum StationBuilder {

    static let stationSize = 60
    static let continuationBatchSize = 30

    static func weightedShuffle<Element>(_ items: [Element], weight: (Element) -> Double) -> [Element] {
        WeightedShuffle.shuffled(items, weight: weight)
    }

    /// Reorders tracks so the same artist rarely plays back-to-back, preserving the
    /// incoming (already weighted) order within each artist.
    static func spacedByArtist(_ tracks: [Track]) -> [Track] {
        var buckets: [String: [Track]] = [:]
        var order: [String] = []
        for track in tracks {
            let key = ArtistNames.key(track.artist)
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(track)
        }

        var result: [Track] = []
        result.reserveCapacity(tracks.count)
        var lastArtist: String?
        while result.count < tracks.count {
            let remainingArtists = order.reduce(0) { $0 + ((buckets[$1]?.isEmpty ?? true) ? 0 : 1) }
            var placed = false
            for key in order {
                guard !(buckets[key]?.isEmpty ?? true) else { continue }
                if key == lastArtist, remainingArtists > 1 { continue }
                result.append(buckets[key]!.removeFirst())
                lastArtist = key
                placed = true
                break
            }
            if !placed {
                for key in order where !(buckets[key]?.isEmpty ?? true) {
                    result.append(buckets[key]!.removeFirst())
                    lastArtist = key
                    break
                }
            }
        }
        return result
    }

    /// Seed-artist station: the seed's own tracks (weight 1) plus tracks by
    /// similar-in-library artists, each weighted by the Last.fm match score. A
    /// song belongs to the artist the library lists it under, guests or not.
    static func artistStation(
        seedArtist: String,
        pool: [Track],
        excluding: Set<URL>,
        limit: Int
    ) async -> [Track] {
        let matches = await SimilarArtistService.shared.similarArtistsInLibrary(toArtist: seedArtist)
        return artistStation(seedArtist: seedArtist, similar: matches, pool: pool, excluding: excluding, limit: limit)
    }

    static func artistStation(
        seedArtist: String,
        similar: [(name: String, match: Double)],
        pool: [Track],
        excluding: Set<URL>,
        limit: Int
    ) -> [Track] {
        var weights: [String: Double] = [:]
        for artist in similar {
            weights[ArtistNames.key(artist.name)] = max(0.1, min(0.95, artist.match))
        }
        weights[ArtistNames.key(seedArtist)] = 1

        let candidates = pool.filter { track in
            !excluding.contains(track.fileURL) && weights[ArtistNames.key(track.artist)] != nil
        }
        guard !candidates.isEmpty else { return [] }

        let shuffled = weightedShuffle(candidates) { weights[ArtistNames.key($0.artist)] ?? 0.1 }
        return Array(spacedByArtist(Array(shuffled.prefix(limit * 2))).prefix(limit))
    }

    /// Seed-track station: an artist station for the track's artist, its guests left
    /// out, with the seed track guaranteed first. Falls back to a pure artist station
    /// when the seed is excluded (e.g. already queued).
    static func trackStation(
        seedTrack: Track,
        pool: [Track],
        excluding: Set<URL>,
        limit: Int
    ) async -> [Track] {
        var station = await artistStation(
            seedArtist: ArtistNames.act(seedTrack.artist),
            pool: pool,
            excluding: excluding,
            limit: limit
        )
        if !excluding.contains(seedTrack.fileURL) {
            station.removeAll { $0.fileURL == seedTrack.fileURL }
            station.insert(seedTrack, at: 0)
        }
        return station
    }

    /// Most-played station: every library track weighted by its scrobble count so
    /// favourites dominate while unplayed tracks still surface for variety.
    static func libraryRadio(
        pool: [Track],
        playCounts: [(key: String, count: Int)],
        excluding: Set<URL>,
        limit: Int
    ) -> [Track] {
        var countByKey: [String: Int] = [:]
        for entry in playCounts { countByKey[entry.key] = entry.count }

        let candidates = pool.filter { !excluding.contains($0.fileURL) }
        guard !candidates.isEmpty else { return [] }

        let weighted = weightedShuffle(candidates) { track in
            1.0 + Double(countByKey[trackKey(track.title, track.artist)] ?? 0)
        }
        return Array(spacedByArtist(Array(weighted.prefix(limit * 2))).prefix(limit))
    }

    /// Crate Dig: underplayed tracks from albums the listener already knows.
    /// An album qualifies when it has enough tracks and enough history that at
    /// least one song has been played; candidates are tracks that sit well below
    /// that album's peak play count — the sides you own but never queue.
    static func crateDig(
        pool: [Track],
        playCounts: [(key: String, count: Int)],
        excluding: Set<URL>,
        limit: Int
    ) -> [Track] {
        crateDig(
            pool: pool, keys: pool.map { trackKey($0.title, $0.artist) },
            playCounts: playCounts, excluding: excluding, limit: limit
        )
    }

    /// Crate Dig over a pool whose listen keys are already folded, `keys[i]`
    /// being `pool[i]`'s. A `day` orders it for that whole day, as Home's mix
    /// wants; without one it is shuffled afresh, as a station wants.
    static func crateDig(
        pool: [Track],
        keys: [String],
        playCounts: [(key: String, count: Int)],
        excluding: Set<URL>,
        limit: Int,
        day: Int64? = nil
    ) -> [Track] {
        var countByKey: [String: Int] = [:]
        for entry in playCounts { countByKey[entry.key] = entry.count }

        var albums: [String: [Int]] = [:]
        for (index, track) in pool.enumerated() where !excluding.contains(track.fileURL) {
            albums[albumKey(track.albumTitle, track.artist), default: []].append(index)
        }

        var scored: [(track: Track, weight: Double)] = []
        for members in albums.values {
            guard members.count >= 4 else { continue }
            let counts = members.map { countByKey[keys[$0]] ?? max(0, pool[$0].playCount) }
            let albumPlays = counts.reduce(0, +)
            let peak = counts.max() ?? 0
            guard albumPlays >= 3, peak >= 2 else { continue }
            let threshold = max(0, peak / 3)
            for (member, count) in zip(members, counts) where count <= threshold {
                let weight = Double(albumPlays) / Double(count + 1) * (1.0 + Double(peak - count))
                scored.append((pool[member], max(weight, 0.1)))
            }
        }
        guard !scored.isEmpty else { return [] }

        let weighted = ordered(scored, day: day).map(\.track)
        return Array(spacedByArtist(Array(weighted.prefix(limit * 2))).prefix(limit))
    }

    private static func ordered(_ scored: [(track: Track, weight: Double)], day: Int64?) -> [(track: Track, weight: Double)] {
        guard let day else { return weightedShuffle(scored) { $0.weight } }
        return DayStableOrder.ordered(scored, day: day, name: { crateName($0.track) }, weight: \.weight)
    }

    private static func crateName(_ track: Track) -> String {
        "\(track.title.lowercased())\u{0}\(track.artist.lowercased())\u{0}\(track.albumTitle.lowercased())"
    }

    private static func trackKey(_ title: String, _ artist: String) -> String {
        SpellingMemo.listenKeys.key(title: title, artist: artist)
    }

    private static func albumKey(_ album: String, _ artist: String) -> String {
        "\(album.lowercased())\u{0}\(artist.lowercased())"
    }
}
