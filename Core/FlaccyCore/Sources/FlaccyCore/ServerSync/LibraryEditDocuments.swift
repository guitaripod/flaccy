import Foundation

/// A song's Get Info edit as Flaccy Server carries it, under `meta/<song key>` where the song key is worked out from
/// the title and artist in the song's own tags, so every library that holds the song finds it whatever it was renamed
/// to. Only the fields the person set are in the document; a field missing from it is the tags' own. A cleared
/// scalar means the person reverted the song. Accepted by every Flaccy Server release (`meta/` takes any object).
///
/// Mirrors `linux/shared/src/library_edit_sync.rs`.
public struct SongEditDocument: Equatable, Sendable {

    public static let scalarPrefix = "meta/"

    public var fields: TrackInfoField
    public var values: TrackInfoValues

    /// Keeps only the values of `fields`, so two documents that set the same fields to the same values are equal.
    public init(fields: TrackInfoField, values: TrackInfoValues) {
        let fields = fields.intersection(.all)
        self.fields = fields
        self.values = TrackInfoValues(
            title: fields.contains(.title) ? values.title : "",
            artist: fields.contains(.artist) ? values.artist : "",
            albumTitle: fields.contains(.albumTitle) ? values.albumTitle : "",
            albumArtist: fields.contains(.albumArtist) ? values.albumArtist : nil,
            trackNumber: fields.contains(.trackNumber) ? values.trackNumber : 0,
            discNumber: fields.contains(.discNumber) ? values.discNumber : nil
        )
    }

    public static func scalarKey(songKey: String) -> String {
        scalarPrefix + songKey
    }

    /// The edit this document asks for.
    public var edit: TrackInfoEdit {
        TrackInfoEdit(fields: fields, values: values)
    }

    public var json: ServerJSON {
        var object: [String: ServerJSON] = ["v": .int(1)]
        if fields.contains(.title) { object["title"] = .string(values.title) }
        if fields.contains(.artist) { object["artist"] = .string(values.artist) }
        if fields.contains(.albumTitle) { object["album"] = .string(values.albumTitle) }
        if fields.contains(.albumArtist) { object["albumArtist"] = values.albumArtist.map(ServerJSON.string) ?? .null }
        if fields.contains(.trackNumber) { object["track"] = .int(Int64(values.trackNumber)) }
        if fields.contains(.discNumber) { object["disc"] = values.discNumber.map { .int(Int64($0)) } ?? .null }
        return .object(object)
    }

    /// Reads a document, keeping only values that pass the same rules a typed edit does; nil for anything else, and
    /// for a document that sets nothing.
    public init?(json: ServerJSON) {
        guard case .object(let object) = json else { return nil }
        var fields: TrackInfoField = []
        var values = TrackInfoValues(title: "", artist: "", albumTitle: "", albumArtist: nil, trackNumber: 0, discNumber: nil)
        if let title = Self.text(object["title"]) {
            fields.insert(.title)
            values.title = title
        }
        if let artist = Self.text(object["artist"]) {
            fields.insert(.artist)
            values.artist = artist
        }
        if let album = Self.text(object["album"]) {
            fields.insert(.albumTitle)
            values.albumTitle = album
        }
        if let credit = object["albumArtist"] {
            if credit == .null {
                fields.insert(.albumArtist)
            } else if let text = Self.text(credit) {
                fields.insert(.albumArtist)
                values.albumArtist = text
            }
        }
        if let track = Self.number(object["track"]) {
            fields.insert(.trackNumber)
            values.trackNumber = track
        }
        if let disc = object["disc"] {
            if disc == .null {
                fields.insert(.discNumber)
            } else if let number = Self.number(disc) {
                fields.insert(.discNumber)
                values.discNumber = number
            }
        }
        guard !fields.isEmpty else { return nil }
        self.init(fields: fields, values: values)
    }

    private static func text(_ value: ServerJSON?) -> String? {
        guard let raw = value?.string else { return nil }
        let cleaned = TrackInfoRules.cleanedText(raw)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func number(_ value: ServerJSON?) -> Int? {
        guard let raw = value?.int, raw >= 1, raw <= Int64(TrackInfoRules.maxNumber) else { return nil }
        return Int(raw)
    }
}

/// An album's year and genre as the person set them, under `pref/album/<key>` where the key is the song key of the
/// album's title and artist as the album page shows them. The document names the album, because a key cannot be
/// read back. An empty text is a detail they cleared, nil one that the device behind the document does not know. Until
/// Flaccy 2.4.1 a cleared detail was written as nil too.
public struct AlbumDetailsDocument: Equatable, Sendable {

    public static let scalarPrefix = "pref/album/"

    public var title: String
    public var artist: String
    public var year: String?
    public var genre: String?

    public init(title: String, artist: String, year: String?, genre: String?) {
        self.title = title
        self.artist = artist
        self.year = year
        self.genre = genre
    }

    public static func scalarKey(albumKey: String) -> String {
        scalarPrefix + albumKey
    }

    public var json: ServerJSON {
        .object([
            "v": .int(1),
            "title": .string(title),
            "artist": .string(artist),
            "year": year.map(ServerJSON.string) ?? .null,
            "genre": genre.map(ServerJSON.string) ?? .null,
        ])
    }

    public init?(json: ServerJSON) {
        guard let title = json["title"]?.string, !title.isEmpty, let artist = json["artist"]?.string else { return nil }
        self.init(
            title: title, artist: artist,
            year: json["year"]?.string.map(TrackInfoRules.cleanedText), genre: json["genre"]?.string.map(TrackInfoRules.cleanedText)
        )
    }
}

/// An album's own volume, under `pref/albumgain/<key>` where the key is the album's as `ServerSongIdentity.albumGainKey`
/// works it out. The document names the album, because a key cannot be read back. A cleared scalar is 0 dB. Every Flaccy
/// Server release accepts it, since `pref/` takes any object.
public struct AlbumGainDocument: Equatable, Sendable {

    public static let scalarPrefix = "pref/albumgain/"

    public var title: String
    public var artist: String
    /// How far the album's songs are raised or lowered, in tenths of a decibel.
    public var tenths: Int

    public init(title: String, artist: String, tenths: Int) {
        self.title = title
        self.artist = artist
        self.tenths = SongGain.clamped(tenths)
    }

    public static func scalarKey(albumKey: String) -> String {
        scalarPrefix + albumKey
    }

    public var json: ServerJSON {
        .object(["v": .int(1), "title": .string(title), "artist": .string(artist), "tenths": .int(Int64(tenths))])
    }

    public init?(json: ServerJSON) {
        guard let title = json["title"]?.string, !title.isEmpty, let artist = json["artist"]?.string,
              let tenths = json["tenths"]?.int
        else { return nil }
        self.init(title: title, artist: artist, tenths: SongGain.fromServer(tenths))
    }
}

/// A song the person hid, under `pref/hidden/<key>` where the key is the one `HiddenSongTable.key` works out. The document names
/// the song, because a key cannot be read back and the list of hidden songs shows it on devices that do not hold its file. A
/// cleared scalar shows the song again. Every Flaccy Server release accepts it, since `pref/` takes any object.
public struct HiddenSongDocument: Equatable, Sendable {

    public static let scalarPrefix = "pref/hidden/"

    public var title: String
    public var artist: String
    public var album: String

    public init(title: String, artist: String, album: String) {
        self.title = title
        self.artist = artist
        self.album = album
    }

    public static func scalarKey(songKey: String) -> String {
        scalarPrefix + songKey
    }

    public var json: ServerJSON {
        .object(["v": .int(1), "title": .string(title), "artist": .string(artist), "album": .string(album)])
    }

    public init?(json: ServerJSON) {
        guard let title = json["title"]?.string, !title.isEmpty, let artist = json["artist"]?.string,
              let album = json["album"]?.string
        else { return nil }
        self.init(title: title, artist: artist, album: album)
    }
}

/// An album title and artist a cover is asked for by.
public struct AlbumCoverName: Hashable, Comparable, Sendable {

    public var title: String
    public var artist: String

    public init(title: String, artist: String) {
        self.title = title
        self.artist = artist
    }

    public static func < (left: AlbumCoverName, right: AlbumCoverName) -> Bool {
        (left.title, left.artist) < (right.title, right.artist)
    }

    public var json: ServerJSON {
        .array([.string(title), .string(artist)])
    }

    public init?(json: ServerJSON) {
        guard let pair = json.array, pair.count >= 2, let title = pair[0].string, !title.isEmpty, let artist = pair[1].string else {
            return nil
        }
        self.init(title: title, artist: artist)
    }
}

/// The picture the person chose for an album, under `pref/cover/<key>`, keyed like the album's year and genre. The
/// document names the picture by the SHA-256 it is stored under on the server and lists the names the album's songs
/// carry. A cleared scalar means the original artwork is back. Every Flaccy Server release accepts it, but only one that
/// lists `album.covers` in `/hello` keeps the pictures.
public struct AlbumCoverDocument: Equatable, Sendable {

    public static let scalarPrefix = "pref/cover/"

    /// How many bytes of names a document lists, which keeps it well under the 4 KiB a server takes for a `pref/` value.
    private static let namesBudget = 2_400

    public var name: AlbumCoverName
    /// The album title and performer pairs the album's songs carry, as many as fit.
    public var names: [AlbumCoverName]
    /// The SHA-256 of the picture, nil when the device could not upload it.
    public var blob: String?

    /// `names` begins with the title and artist the album page shows. Nil when there is no name to file the picture under.
    public init?(names: [AlbumCoverName], blob: String) {
        guard let first = names.first, !first.title.isEmpty else { return nil }
        var room = Self.namesBudget
        name = first
        self.names = Array(names.dropFirst().prefix { other in
            let size = other.title.utf8.count + other.artist.utf8.count + 6
            defer { room -= min(size, room) }
            return size <= room
        })
        self.blob = blob
    }

    public static func scalarKey(albumKey: String) -> String {
        scalarPrefix + albumKey
    }

    public var json: ServerJSON {
        .object([
            "v": .int(1),
            "title": .string(name.title),
            "artist": .string(name.artist),
            "names": .array(names.map(\.json)),
            "blob": blob.map(ServerJSON.string) ?? .null,
        ])
    }

    public init?(json: ServerJSON) {
        guard let title = json["title"]?.string, !title.isEmpty, let artist = json["artist"]?.string else { return nil }
        name = AlbumCoverName(title: title, artist: artist)
        names = (json["names"]?.array ?? []).compactMap(AlbumCoverName.init(json:))
        blob = (json["blob"]?.string).flatMap { Self.isBlobHash($0) ? $0 : nil }
    }

    /// True for the 64 lowercase hex characters a stored picture is named by.
    private static func isBlobHash(_ text: String) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

/// A smart playlist as Flaccy Server carries it, under `pref/smart/<sync id>`: its name, its rules and when it was
/// made. A cleared scalar means it was deleted. A playlist whose document would pass the 4 KiB preference limit stays
/// on its device.
public struct SmartPlaylistDocument: Equatable, Sendable {

    public static let scalarPrefix = "pref/smart/"

    public var name: String
    public var rules: SmartPlaylistRules
    public var createdAtMs: Int64

    public init(name: String, rules: SmartPlaylistRules, createdAtMs: Int64) {
        self.name = name
        self.rules = rules
        self.createdAtMs = createdAtMs
    }

    public static func scalarKey(syncID: String) -> String {
        scalarPrefix + syncID
    }

    /// The rules travel as their stored JSON text, so a seed above `Int64.max` survives every JSON reader on the way.
    public var json: ServerJSON {
        .object(["v": .int(1), "name": .string(name), "rules": .string(rules.encoded()), "createdAt": .int(createdAtMs)])
    }

    public init?(json: ServerJSON) {
        guard let name = json["name"]?.string.map(TrackInfoRules.cleanedText), !name.isEmpty,
              let text = json["rules"]?.string,
              let rules = SmartPlaylistRules.decoded(text)
        else { return nil }
        self.init(name: name, rules: rules, createdAtMs: json["createdAt"]?.int ?? 0)
    }
}
