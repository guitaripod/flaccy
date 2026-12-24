import Foundation
import MidgarCore
import FlaccyCore
import GRDB

/// One release as the library shows it: the title and artist it is filed under, what is known about it, and its songs in
/// album order.
public struct GroupedAlbum: Sendable {
    public let title: String
    public let artist: String
    public let info: AlbumInfoRecord?
    public let tracks: [LightTrackRecord]
}

extension DatabaseManager {

    /// An album's metadata row, resolved field by field rather than row by row.
    ///
    /// A compilation is credited to someone no metadata provider has ever heard
    /// of ("Various Artists"), so enrichment keeps asking under the performing
    /// artists and the answers land on *their* rows. The credited release still
    /// gets a row of its own — it is where the adopted cover lives — and taking
    /// that row whole would hand the album a nil year while the real one sits
    /// one row over, which is exactly how a soundtrack lost its 2007 the moment
    /// it gained its cover. A release folded from its discs keeps its rows under
    /// the disc titles, so each track's title is asked about under its own
    /// settled credit before its performing artist. An empty year or genre is one
    /// the person cleared, and no other row fills it in.
    private static func albumInfo(
        title: String,
        credit: String,
        tracks: [LightTrackRecord],
        rows: [String: AlbumInfoRecord]
    ) -> AlbumInfoRecord? {
        let keys = ["\(title)\0\(credit)"]
            + tracks.flatMap { ["\($0.albumTitle)\0\($0.credit)", "\($0.albumTitle)\0\($0.artist)"] }
        var resolved: AlbumInfoRecord?
        for key in keys {
            guard let row = rows[key] else { continue }
            guard var merged = resolved else {
                resolved = row
                continue
            }
            if merged.year == nil { merged.year = row.year }
            if merged.genre == nil { merged.genre = row.genre }
            if merged.coverArtURL == nil { merged.coverArtURL = row.coverArtURL }
            if merged.musicBrainzID == nil { merged.musicBrainzID = row.musicBrainzID }
            resolved = merged
            if merged.year != nil, merged.genre != nil, merged.coverArtURL != nil { break }
        }
        return resolved
    }

    /// Normalizes album+lead-artist into a grouping key so tracks whose titles
    /// differ only by case/punctuation, or whose ARTIST tags carry per-track
    /// featuring credits ("50 Cent Feat. Eminem"), still collapse into one album.
    /// A trailing disc marker is dropped first, so the four discs of one release
    /// are one album rather than four cards.
    /// Groups on the release *credit*, not the performing artist, so a
    /// compilation is one album rather than one per performer. `credit` is the
    /// settled `albumArtist`; a row `resolveAlbumCredits()` has not reached yet
    /// falls back to its own artist, which is the grouping that predates
    /// compilations.
    static func albumGroupingKey(albumTitle: String, credit: String) -> String {
        LibraryHygiene.albumTitleKey(LibraryHygiene.releaseTitle(albumTitle)) + "\u{0}" + LibraryHygiene.artistKey(credit)
    }

    /// Loads every album as a raw pressings-level group (exact album title +
    /// artist). Edition folding happens in `LibraryHygiene.consolidateAlbums`
    /// after these light records become `Track`s, so quality ranking and
    /// `duplicateKey` dedupe stay in one place shared with Linux.
    ///
    /// The album details come from `albumInfo_on_title_artist_details` alone.
    /// The table stores each cover ahead of the year and genre, so reading them
    /// from the rows walks every cover's overflow pages, about 150 MB for a
    /// thousand albums on a cold launch.
    ///
    /// Only the two reads hold the database; grouping and ordering twelve
    /// thousand songs happens after it is released, so a launch's other reads
    /// (Home's covers among them) are not kept waiting behind the sort.
    public func fetchAlbumsWithTracksLightweight() throws -> [GroupedAlbum] {
        let (allTracks, albumInfoByKey) = try dbQueue.read { db in try Self.lightweightAlbumRows(db) }
        return Self.groupedAlbums(allTracks, albumInfoByKey: albumInfoByKey)
    }

    /// The two reads `fetchAlbumsWithTracksLightweight` groups: every song's light row, and every album's details by
    /// `title ␀ artist`.
    static func lightweightAlbumRows(_ db: Database) throws -> ([LightTrackRecord], [String: AlbumInfoRecord]) {
        let columns: [Column] = [
            Column("id"), Column("fileURL"), Column("title"), Column("artist"),
            Column("albumTitle"), Column("albumArtist"), Column("trackNumber"), Column("discNumber"), Column("duration"),
            Column("dateAdded"), Column("lastPlayed"), Column("playCount"),
            Column("loved"), Column("codec"), Column("bitDepth"),
            Column("sampleRate"), Column("channels"),
            Column("fileModifiedMs"), Column("revision"), Column("revisedAt"),
            Column("taggedYear"), Column("taggedGenre"),
        ]

        let allTracks = try LightTrackRecord.fetchAll(db,
            TrackRecord.select(columns)
                .order(Column("albumTitle").collating(.localizedCaseInsensitiveCompare).asc,
                       Column("artist").collating(.localizedCaseInsensitiveCompare).asc,
                       Column("trackNumber").asc,
                       Column("title").collating(.localizedCaseInsensitiveCompare).asc)
        )

        let allAlbumInfos = try Row.fetchAll(db, sql: """
            SELECT id, title, artist, coverArtURL, musicBrainzID, year, genre, lastFetched
            FROM albumInfo
        """)
        var albumInfoByKey = [String: AlbumInfoRecord]()
        for row in allAlbumInfos {
            let info = AlbumInfoRecord(
                id: row["id"],
                title: row["title"],
                artist: row["artist"],
                coverArtURL: row["coverArtURL"],
                coverArtData: nil,
                musicBrainzID: row["musicBrainzID"],
                year: row["year"],
                genre: row["genre"],
                lastFetched: row["lastFetched"]
            )
            let key = "\(info.title)\0\(info.artist)"
            albumInfoByKey[key] = info
        }
        return (allTracks, albumInfoByKey)
    }

    /// Folds songs into the releases they are filed under, each shown under the title and artist most of its songs give it
    /// (`ArtistNames.album`).
    static func groupedAlbums(
        _ allTracks: [LightTrackRecord], albumInfoByKey: [String: AlbumInfoRecord]
    ) -> [GroupedAlbum] {
        var groupKeys: [String: String] = [:]
        var order: [String] = []
        var map: [String: [LightTrackRecord]] = [:]
        for track in allTracks {
            let spelling = track.albumTitle + "\u{0}" + track.credit
            let groupKey = groupKeys[spelling] ?? Self.albumGroupingKey(albumTitle: track.albumTitle, credit: track.credit)
            groupKeys[spelling] = groupKey
            if map[groupKey] == nil { order.append(groupKey) }
            map[groupKey, default: []].append(track)
        }

        return order.compactMap { groupKey in
            guard let tracks = map[groupKey], !tracks.isEmpty else { return nil }
            let displayTitle = LibraryHygiene.releaseTitle(AlbumCredit.majority(of: tracks.map(\.albumTitle)))
            let displayArtist = ArtistNames.album(credits: tracks.map(\.credit), performers: tracks.map(\.artist))
            let orderedTracks = TrackOrdering.ordered(
                tracks,
                number: { $0.trackNumber },
                path: { $0.fileURL },
                title: { $0.title },
                disc: { track in
                    if RemoteTrackPath(path: track.fileURL) != nil,
                       let marker = LibraryHygiene.discMarker(inAlbumTitle: track.albumTitle) {
                        return marker.number
                    }
                    return track.discNumber
                }
            )
            let row = Self.albumInfo(title: displayTitle, credit: displayArtist, tracks: tracks, rows: albumInfoByKey)
            let info = Self.shown(row, title: displayTitle, artist: displayArtist, songs: orderedTracks)
            return GroupedAlbum(title: displayTitle, artist: displayArtist, info: info, tracks: orderedTracks)
        }
    }

    /// What an album shows: what `row` says and, where that is nothing, what its `songs` state. An empty detail is an answer, the
    /// person cleared it, and shows as none.
    private static func shown(
        _ row: AlbumInfoRecord?, title: String, artist: String, songs: [LightTrackRecord]
    ) -> AlbumInfoRecord? {
        let year = row?.year ?? SongDetails.albumYear(of: songs.compactMap(\.taggedYear))
        let genre = row?.genre ?? SongDetails.albumGenre(of: songs.compactMap(\.taggedGenre))
        guard row != nil || year != nil || genre != nil else { return nil }
        var info = row ?? AlbumInfoRecord(title: title, artist: artist)
        info.year = year.flatMap { $0.isEmpty ? nil : $0 }
        info.genre = genre.flatMap { $0.isEmpty ? nil : $0 }
        return info
    }

    /// Returns the larger of the enrichment cover and the embedded file artwork,
    /// since either source can be the low-resolution one for a given album.
    /// When the exact names miss, falls back to the largest art among the names
    /// the release's songs are stored under: another edition's title, after
    /// edition grouping folds a remaster into a deluxe card, or a performer with
    /// guests, since a single by "Pitbull feat. Ke$ha" is shown as Pitbull's.
    public func fetchAlbumArtwork(title: String, artist: String) throws -> Data? {
        if let playlistId = PlaylistCover.playlistId(title: title, artist: artist) {
            return try playlistCover(id: playlistId)
        }
        return try dbQueue.read { db in
            if let chosen = try Self.customCover(db: db, title: title, artist: artist) {
                return chosen
            }
            if let exact = try Self.artworkPair(db: db, title: title, artist: artist) {
                return exact
            }
            var best: Data?
            for stored in try Self.storedNames(db: db, title: title, artist: artist) {
                if let chosen = try Self.customCover(db: db, title: stored.title, artist: stored.artist) {
                    return chosen
                }
                guard let candidate = try Self.artworkPair(db: db, title: stored.title, artist: stored.artist) else {
                    continue
                }
                if best.map({ candidate.count > $0.count }) ?? true {
                    best = candidate
                }
            }
            return best
        }
    }

    /// The titles and performers the songs of the release shown as `title` by `artist` are stored under. Every arm reads an
    /// index alone, so a release without a cover costs next to nothing to ask about.
    private static func storedNames(db: Database, title: String, artist: String) throws -> [AlbumKey] {
        let release = CoverChange.release(title)
        let act = ArtistNames.key(artist)
        return try Row.fetchAll(
            db,
            sql: """
                SELECT albumTitle AS title, artist FROM tracks WHERE artist = ?1
                UNION
                SELECT title, artist FROM albumInfo WHERE artist = ?1
                UNION
                SELECT albumTitle, artist FROM tracks WHERE albumTitle = ?2
                """,
            arguments: [artist, title]
        ).compactMap { row in
            let stored = AlbumKey(title: row["title"], artist: row["artist"])
            guard ArtistNames.key(stored.artist) == act, CoverChange.release(stored.title) == release else { return nil }
            return stored
        }
    }

    /// The cover the person chose themselves, which outranks every embedded
    /// and downloaded one and is never written by enrichment. One chosen while a
    /// compilation was still filed under its busiest performer is stored under its
    /// performers alone, so a release credit asks for theirs when it has none: the
    /// one over the most songs, leaving out a performer whose own album of that
    /// title it may be for. The row is found first, so one picture is read however
    /// many performers carry a copy.
    private static func customCover(db: Database, title: String, artist: String) throws -> Data? {
        try Row.fetchOne(
            db,
            sql: """
                SELECT customCoverData FROM albumInfo WHERE id = (
                    SELECT chosen.id FROM albumInfo chosen
                    WHERE chosen.title = :title AND chosen.customCoverData IS NOT NULL AND (
                        chosen.artist = :artist
                        OR chosen.artist IN (
                            SELECT artist FROM tracks WHERE albumTitle = :title
                            GROUP BY artist HAVING MIN(COALESCE(albumArtist, '') = :artist)
                        )
                    )
                    ORDER BY chosen.artist = :artist DESC, (
                        SELECT COUNT(*) FROM tracks WHERE albumTitle = :title AND artist = chosen.artist
                    ) DESC, chosen.id
                    LIMIT 1
                )
                """,
            arguments: ["title": title, "artist": artist]
        )?["customCoverData"]
    }

    /// Stores a person-chosen cover under every key a surface can ask for this
    /// release by: tracks look their art up by their own album title and
    /// performing artist, album cards by the grouped title and artist.
    public func saveCustomCover(_ data: Data, forKeys keys: [(title: String, artist: String)]) throws {
        try dbQueue.write { db in
            for key in keys {
                try db.execute(sql: """
                    INSERT INTO albumInfo (title, artist, customCoverData) VALUES (?, ?, ?)
                    ON CONFLICT(title, artist) DO UPDATE SET customCoverData = excluded.customCoverData
                    """, arguments: [key.title, key.artist, data])
            }
            try ServerSyncRecorder(db, gate: serverSyncGate)?.albumCoverSet(
                names: keys.map { AlbumCoverName(title: $0.title, artist: $0.artist) }, data: data
            )
        }
    }

    public func clearCustomCover(forKeys keys: [(title: String, artist: String)]) throws {
        try dbQueue.write { db in
            for key in keys {
                try db.execute(
                    sql: "UPDATE albumInfo SET customCoverData = NULL WHERE title = ? AND artist = ?",
                    arguments: [key.title, key.artist]
                )
            }
            try ServerSyncRecorder(db, gate: serverSyncGate)?.albumCoverCleared(
                names: keys.map { AlbumCoverName(title: $0.title, artist: $0.artist) }
            )
        }
    }

    public func hasCustomCover(forKeys keys: [(title: String, artist: String)]) -> Bool {
        (try? dbQueue.read { db in
            for key in keys where try Self.customCover(db: db, title: key.title, artist: key.artist) != nil {
                return true
            }
            return false
        }) ?? false
    }

    private static func artworkPair(db: Database, title: String, artist: String) throws -> Data? {
        let cover: Data? = try Row.fetchOne(
            db,
            sql: "SELECT coverArtData FROM albumInfo WHERE title = ? AND artist = ? AND coverArtData IS NOT NULL",
            arguments: [title, artist]
        )?["coverArtData"]
        let embedded: Data? = try Row.fetchOne(
            db,
            sql: """
                SELECT artworkData FROM tracks
                WHERE albumTitle = ? AND artist = ? AND artworkData IS NOT NULL
                ORDER BY LENGTH(artworkData) DESC LIMIT 1
                """,
            arguments: [title, artist]
        )?["artworkData"]
        switch (cover, embedded) {
        case let (c?, e?): return e.count > c.count ? e : c
        case let (c?, nil): return c
        case let (nil, e?): return e
        default: return nil
        }
    }

    func fetchAlbumsWithTracks() throws -> [(album: AlbumInfoRecord?, tracks: [TrackRecord])] {
        try dbQueue.read { db in
            let allTracks = try TrackRecord
                .order(Column("albumTitle").collating(.localizedCaseInsensitiveCompare).asc,
                       Column("artist").collating(.localizedCaseInsensitiveCompare).asc,
                       Column("trackNumber").asc,
                       Column("title").collating(.localizedCaseInsensitiveCompare).asc)
                .fetchAll(db)

            let allAlbumInfos = try AlbumInfoRecord.fetchAll(db)
            var albumInfoByKey = [String: AlbumInfoRecord]()
            for info in allAlbumInfos {
                albumInfoByKey["\(info.title)\0\(info.artist)"] = info
            }

            let grouped: [(key: String, tracks: [TrackRecord])] = {
                var order: [String] = []
                var map: [String: [TrackRecord]] = [:]
                for track in allTracks {
                    let key = "\(track.albumTitle)\0\(track.artist)"
                    if map[key] == nil {
                        order.append(key)
                    }
                    map[key, default: []].append(track)
                }
                return order.map { (key: $0, tracks: map[$0]!) }
            }()

            return grouped.compactMap { group in
                guard group.tracks.first != nil else { return nil }
                return (album: albumInfoByKey[group.key], tracks: group.tracks)
            }
        }
    }
}
