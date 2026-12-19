import Foundation

/// A song as Play On names it: the sync protocol's `SongRef` without its fingerprint (docs/server/PROTOCOL.md section 9.1).
/// Mirrors `play_on::song` in `linux/shared`.
public struct PlayOnSong: Sendable, Hashable {
    public var songKey: String
    public var title: String
    public var artist: String
    public var album: String
    public var durationMs: Int64
    public var mbid: String?
    public var albumKey: String?
    public var relPath: String?

    public init(
        songKey: String, title: String = "", artist: String = "", album: String = "", durationMs: Int64 = 0,
        mbid: String? = nil, albumKey: String? = nil, relPath: String? = nil
    ) {
        self.songKey = songKey
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = durationMs
        self.mbid = mbid
        self.albumKey = albumKey
        self.relPath = relPath
    }

    /// Reads a song; `nil` unless it has a song key.
    public init?(json: PlayOnJSON) {
        guard json.isObject, let key = json["songKey"].string, !key.isEmpty else { return nil }
        self.init(
            songKey: key,
            title: json["title"].string ?? "",
            artist: json["artist"].string ?? "",
            album: json["album"].string ?? "",
            durationMs: json["durationMs"].int ?? 0,
            mbid: json["mbid"].string,
            albumKey: json["albumKey"].string,
            relPath: json["relPath"].string
        )
    }

    public var json: PlayOnJSON {
        var object: [String: PlayOnJSON] = [
            "songKey": .string(songKey), "title": .string(title), "artist": .string(artist), "album": .string(album),
            "durationMs": .int(durationMs),
        ]
        if let mbid { object["mbid"] = .string(mbid) }
        if let albumKey { object["albumKey"] = .string(albumKey) }
        if let relPath { object["relPath"] = .string(relPath) }
        return .object(object)
    }

    /// What the song costs in a frame, counted the same way on every client so a queue is cut at the same songs: 128 for the
    /// keys, numbers and punctuation, plus each text's UTF-8 bytes, one more for each quote or backslash and five more for each
    /// control character. It is never less than the song's JSON.
    public var weight: Int {
        128 + [songKey, title, artist, album, mbid, albumKey, relPath].compactMap { $0 }.map(Self.textWeight).reduce(0, +)
    }

    /// A text's cost in a frame: its UTF-8 bytes, one more for each quote or backslash, five more for each control character.
    public static func textWeight(_ text: String) -> Int {
        text.utf8.count + text.unicodeScalars.reduce(0) { total, scalar in
            switch scalar.value {
            case 0x22, 0x5C: total + 1
            case ..<0x20: total + 5
            default: total
            }
        }
    }

    /// Reads a JSON array of songs, skipping entries that are not songs.
    public static func songs(_ json: PlayOnJSON) -> [PlayOnSong] {
        (json.array ?? []).compactMap(PlayOnSong.init(json:))
    }

    public static func json(_ songs: [PlayOnSong]) -> PlayOnJSON {
        .array(songs.map(\.json))
    }
}
