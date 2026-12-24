import FlaccyCore
import Foundation
import GRDB

/// The pictures a person chose for their albums, on every linked device: what this device offers the server, which pictures it still
/// has to fetch, and where a fetched one goes.
///
/// `sync_covers` remembers, per album, the picture that is both on this device and known to the server, so nothing is hashed to find
/// out what changed and a picture the server never took is never cleared by it. Mirrors `linux/library/src/server_sync/album_covers.rs`.
enum AlbumCovers {

    /// The `/hello` feature of a server that keeps album pictures.
    static let feature = "album.covers"
    static let maxBytes = 2 * 1024 * 1024

    /// What an album's cover scalar says once the pending changes are folded over the base.
    struct Visible {
        var deleted: Bool
        var document: AlbumCoverDocument?
    }

    private struct Held {
        var blob: String
        var names: [AlbumCoverName]
    }

    static func fits(_ data: Data) -> Bool {
        !data.isEmpty && data.count <= maxBytes
    }

    /// True when a chosen cover is to be recorded: the server keeps them and has been offered the ones chosen before.
    static func records(_ db: Database) throws -> Bool {
        try SyncMeta.get(db, SyncMeta.albumCovers) != nil && SyncMeta.get(db, SyncMeta.albumCoversImported) != nil
    }

    static func scalarKey(of name: AlbumCoverName) throws -> String {
        AlbumCoverDocument.scalarKey(albumKey: try SyncSongRefs.songKey(title: name.title, artist: name.artist))
    }

    private static func held(_ db: Database, owner: String) throws -> Held? {
        guard let row = try Row.fetchOne(db, sql: "SELECT blob, names_json FROM sync_covers WHERE owner = ?", arguments: [owner]) else {
            return nil
        }
        return Held(blob: row["blob"], names: names(row["names_json"]))
    }

    private static func names(_ text: String) -> [AlbumCoverName] {
        (ServerJSON(text: text)?.array ?? []).compactMap(AlbumCoverName.init(json:))
    }

    private static func hold(_ db: Database, owner: String, blob: String, names: [AlbumCoverName]) throws {
        guard let text = ServerJSON.array(names.map(\.json)).text else { throw ServerSyncStoreError.unencodable }
        try db.execute(
            sql: """
                INSERT INTO sync_covers (owner, blob, names_json) VALUES (?, ?, ?)
                ON CONFLICT(owner) DO UPDATE SET blob = excluded.blob, names_json = excluded.names_json
                """,
            arguments: [owner, blob, text]
        )
    }

    static func letGo(_ db: Database, owner: String) throws {
        try db.execute(sql: "DELETE FROM sync_covers WHERE owner = ?", arguments: [owner])
    }

    private static func picture(_ db: Database, _ name: AlbumCoverName) throws -> Data? {
        try Data.fetchOne(
            db, sql: "SELECT customCoverData FROM albumInfo WHERE title = ? AND artist = ? AND customCoverData IS NOT NULL",
            arguments: [name.title, name.artist]
        )
    }

    /// The picture `hash` as an album here holds it now.
    static func data(_ db: Database, hash: String) throws -> Data? {
        for text in try String.fetchAll(db, sql: "SELECT names_json FROM sync_covers WHERE blob = ?", arguments: [hash]) {
            if let name = names(text).first, let data = try picture(db, name), SyncMaterializer.hexDigest(data) == hash { return data }
        }
        return nil
    }

    /// The mutation that puts `data` on the server as the cover of the album `names` begins with, noting that this device holds it.
    static func mutation(_ db: Database, names: [AlbumCoverName], data: Data, stamp: Int64? = nil) throws -> NewMutation? {
        let hash = SyncMaterializer.hexDigest(data)
        guard let document = AlbumCoverDocument(names: names, blob: hash) else { return nil }
        let key = try scalarKey(of: document.name)
        guard ServerScalarRules.isValid(key: key, value: document.json) else { return nil }
        let owner = SyncPending.scalarKey(key)
        try hold(db, owner: owner, blob: hash, names: names)
        return NewMutation("scalar.set", ["key": .string(key), "value": document.json], touches: [owner], stamp: stamp)
    }

    /// The covers chosen before the server could keep them, for the albums it names no picture for.
    static func offers(_ db: Database, stamp: Int64) throws -> [NewMutation] {
        var offers: [NewMutation] = []
        for names in try chosenAlbums(db) {
            guard let shown = names.first else { continue }
            let key = try scalarKey(of: shown)
            guard try SyncBase.scalar(db, key: key) == nil, try held(db, owner: SyncPending.scalarKey(key)) == nil,
                  let data = try picture(db, shown), fits(data),
                  let mutation = try mutation(db, names: names, data: data, stamp: stamp)
            else { continue }
            offers.append(mutation)
        }
        return offers
    }

    private struct Picture: Hashable {
        var release: String
        var hash: String
    }

    /// The albums with a chosen cover, each as the names its picture is stored under with the one its page most likely shows first:
    /// the credit most of its songs carry, then a name no song performs under, then the busiest performer.
    private static func chosenAlbums(_ db: Database) throws -> [[AlbumCoverName]] {
        var order: [Picture] = []
        var pictures: [Picture: [AlbumCoverName]] = [:]
        let rows = try Row.fetchCursor(
            db, sql: "SELECT title, artist, customCoverData FROM albumInfo WHERE customCoverData IS NOT NULL ORDER BY id"
        )
        while let row = try rows.next() {
            let name = AlbumCoverName(title: row["title"], artist: row["artist"])
            let release = LibraryHygiene.consolidationBaseTitle(LibraryHygiene.releaseTitle(name.title))
            let picture = Picture(release: release, hash: SyncMaterializer.hexDigest(row["customCoverData"]))
            if pictures[picture] == nil { order.append(picture) }
            pictures[picture, default: []].append(name)
        }
        return try order.flatMap { try byCredit(db, pictures[$0] ?? []) }.map { album in
            let shown = try shownName(db, album)
            return [shown] + album.filter { $0 != shown }
        }
    }

    /// Splits names that share a title and a picture by the artist they belong to, so one picture chosen for two artists' albums of a
    /// name stays two covers.
    private static func byCredit(_ db: Database, _ names: [AlbumCoverName]) throws -> [[AlbumCoverName]] {
        var albums: [String: [AlbumCoverName]] = [:]
        for name in names {
            albums[LibraryHygiene.artistKey(try credit(db, name) ?? name.artist), default: []].append(name)
        }
        return albums.sorted { $0.key < $1.key }.map(\.value)
    }

    private static func credit(_ db: Database, _ name: AlbumCoverName) throws -> String? {
        try String.fetchOne(
            db,
            sql: """
                SELECT albumArtist FROM tracks WHERE albumTitle = ? AND artist = ? AND COALESCE(albumArtist, '') <> ''
                GROUP BY albumArtist ORDER BY COUNT(*) DESC, albumArtist LIMIT 1
                """,
            arguments: [name.title, name.artist]
        )
    }

    private static func shownName(_ db: Database, _ names: [AlbumCoverName]) throws -> AlbumCoverName {
        let credits = Set(try names.compactMap { try credit(db, $0) })
        var best = (rank: (0, 0, -1), name: names[0])
        for name in names {
            let songs = try Int.fetchOne(
                db, sql: "SELECT COUNT(*) FROM tracks WHERE albumTitle = ? AND artist = ?", arguments: [name.title, name.artist]
            ) ?? 0
            let rank = (credits.contains(name.artist) ? 1 : 0, songs == 0 ? 1 : 0, songs)
            if rank > best.rank { best = (rank, name) }
        }
        return best.name
    }

    /// The names the album's songs carry here, the one its page shows first. Empty when the library holds none of its songs.
    private static func namesHere(_ db: Database, _ document: AlbumCoverDocument) throws -> [AlbumCoverName] {
        let titles = Set([document.name.title] + document.names.map(\.title)).sorted()
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT DISTINCT albumTitle, artist, albumArtist FROM tracks
                WHERE albumTitle IN (\(databaseQuestionMarks(count: titles.count)))
                """,
            arguments: StatementArguments(titles)
        )
        let act = LibraryHygiene.artistKey(document.name.artist)
        let listed = Set([document.name] + document.names)
        var names = Set<AlbumCoverName>()
        for row in rows {
            let name = AlbumCoverName(title: row["albumTitle"], artist: row["artist"])
            let credit: String? = row["albumArtist"]
            if listed.contains(name) || LibraryHygiene.artistKey(name.artist) == act || credit.map(LibraryHygiene.artistKey) == act {
                names.insert(name)
            }
        }
        guard !names.isEmpty else { return [] }
        names.remove(document.name)
        return [document.name] + names.sorted()
    }

    /// Writes `data` as the chosen cover of each name, and with `onlyMissing` only where none is chosen. Answers the names written.
    private static func write(_ db: Database, _ names: [AlbumCoverName], data: Data, onlyMissing: Bool) throws -> [AlbumCoverName] {
        let statement = try db.cachedStatement(sql: """
            INSERT INTO albumInfo (title, artist, customCoverData) VALUES (?, ?, ?)
            ON CONFLICT(title, artist) DO UPDATE SET customCoverData = excluded.customCoverData
            \(onlyMissing ? "WHERE albumInfo.customCoverData IS NULL" : "")
            """)
        var written: [AlbumCoverName] = []
        for name in names {
            try statement.execute(arguments: [name.title, name.artist, data])
            if db.changesCount > 0 { written.append(name) }
        }
        return written
    }

    /// Brings an album's cover in line with what the server now says. A picture not held yet is left to `missing`; one already held
    /// only reaches songs that arrived since. Answers the names whose cover changed.
    static func settle(_ db: Database, key: String, visible: Visible?) throws -> [AlbumCoverName] {
        let owner = SyncPending.scalarKey(key)
        guard let visible, let held = try held(db, owner: owner) else { return [] }
        if visible.deleted {
            try letGo(db, owner: owner)
            for name in held.names {
                try db.execute(
                    sql: "UPDATE albumInfo SET customCoverData = NULL WHERE title = ? AND artist = ?", arguments: [name.title, name.artist]
                )
            }
            return held.names
        }
        guard let document = visible.document, document.blob == held.blob else { return [] }
        guard let first = held.names.first, let data = try picture(db, first) else {
            try letGo(db, owner: owner)
            return []
        }
        let arrived = try namesHere(db, document).filter { !held.names.contains($0) }
        guard !arrived.isEmpty else { return [] }
        let written = try write(db, arrived, data: data, onlyMissing: true)
        if !written.isEmpty { try hold(db, owner: owner, blob: held.blob, names: held.names + written) }
        return written
    }

    /// The pictures the server names for albums that are here, that this device does not hold, oldest choice first. Those with a change
    /// still waiting to be sent are left for the round after it.
    static func missing(_ db: Database) throws -> [AlbumCoverNeed] {
        let end = AlbumCoverDocument.scalarPrefix.dropLast() + "0"
        let rows = try String.fetchAll(
            db,
            sql: """
                SELECT b.value_json FROM sync_base b LEFT JOIN sync_covers c ON c.owner = 'scalar:' || b.id
                WHERE b.kind = 'scalar' AND b.id >= ? AND b.id < ? AND b.deleted = 0
                  AND json_extract(b.value_json, '$.value.blob') IS NOT NULL
                  AND json_extract(b.value_json, '$.value.blob') IS NOT c.blob
                """,
            arguments: [AlbumCoverDocument.scalarPrefix, String(end)]
        )
        var needs: [(need: AlbumCoverNeed, stamp: Int64)] = []
        for text in rows {
            guard let scalar = ServerJSON(text: text), let key = scalar["key"]?.string, let value = scalar["value"],
                  let document = AlbumCoverDocument(json: value), let hash = document.blob,
                  try !namesHere(db, document).isEmpty,
                  try !SyncPending.isWaiting(db, touching: SyncPending.scalarKey(key))
            else { continue }
            needs.append((AlbumCoverNeed(key: key, hash: hash), scalar["stamp"]?.int ?? 0))
        }
        return needs.sorted { $0.stamp < $1.stamp }.map(\.need)
    }

    /// Stores a fetched picture for the album that names it, unless it is not the picture asked for or the choice changed meanwhile.
    /// Answers the names whose cover changed.
    static func apply(_ db: Database, need: AlbumCoverNeed, data: Data) throws -> Set<AlbumCoverName> {
        let owner = SyncPending.scalarKey(need.key)
        guard SyncMaterializer.hexDigest(data) == need.hash, try !SyncPending.isWaiting(db, touching: owner),
              let scalar = try SyncBase.scalar(db, key: need.key), !scalar.deleted,
              let document = AlbumCoverDocument(json: try ServerCoreBridge.json(scalar.value)), document.blob == need.hash
        else { return [] }
        let names = try namesHere(db, document)
        guard !names.isEmpty else { return [] }
        _ = try write(db, names, data: data, onlyMissing: false)
        try hold(db, owner: owner, blob: need.hash, names: names)
        return Set(names)
    }

    /// The pictures a mutation names for albums.
    static func hashes(in mutation: ServerMutation) -> [String] {
        switch mutation.name {
        case "scalar.set":
            return [hash(key: mutation.args["key"], value: mutation.args["value"])].compactMap { $0 }
        case SyncPending.reseed:
            return (mutation.args["entities"]?.array ?? []).compactMap { hash(key: $0["id"], value: $0["value"]?["value"]) }
        default:
            return []
        }
    }

    private static func hash(key: ServerJSON?, value: ServerJSON?) -> String? {
        guard let key = key?.string, key.hasPrefix(AlbumCoverDocument.scalarPrefix), let value else { return nil }
        return AlbumCoverDocument(json: value)?.blob
    }

    /// The mutation without the picture it names when that is one of `hashes`. A reseed keeps its names: another device holds the picture.
    static func removing(_ hashes: Set<String>, from mutation: ServerMutation) -> ServerMutation {
        guard mutation.name == "scalar.set", let named = hash(key: mutation.args["key"], value: mutation.args["value"]),
              hashes.contains(named), case .object(var args) = mutation.args, case .object(var value)? = args["value"]
        else { return mutation }
        value["blob"] = .null
        args["value"] = .object(value)
        var changed = mutation
        changed.args = .object(args)
        return changed
    }

    /// Takes pictures that cannot be uploaded out of the album covers not yet sent.
    static func strip(_ db: Database, _ hashes: Set<String>) throws {
        let rows = try Row.fetchAll(
            db, sql: "SELECT mutation_id, args_json FROM sync_pending WHERE acked = 0 AND name = 'scalar.set' AND args_json LIKE '%pref%cover%'"
        )
        for row in rows {
            guard let args = ServerJSON(text: row["args_json"]) else { continue }
            let mutation = ServerMutation(id: row["mutation_id"], name: "scalar.set", stamp: 0, args: args)
            let changed = removing(hashes, from: mutation)
            guard changed.args != args, let text = changed.args.text else { continue }
            try db.execute(sql: "UPDATE sync_pending SET args_json = ? WHERE mutation_id = ?", arguments: [text, mutation.id])
        }
    }
}
