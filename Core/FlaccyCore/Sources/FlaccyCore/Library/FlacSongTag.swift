import Foundation

/// What a FLAC file's comments say about its song, for a system that plays the file and does not read them.
struct FlacSongTag: Equatable, Sendable {

    /// The title, artist, album and album artist, each nil when the file does not state it.
    let names: [String?]
    /// 0 when the file states none.
    let trackNumber: Int
    /// The dates and genres, for `SongDetails`.
    let fields: [SongDetails.Field]

    /// Nil when the file at `url` is no FLAC file or has no comments.
    init?(of url: URL) {
        self.init(comments: FlacTag.comments(of: url))
    }

    init?(comments: [String: [String]]) {
        guard !comments.isEmpty else { return nil }
        func first(_ keys: String...) -> String? {
            keys.lazy.compactMap { comments[$0]?.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }.first
        }
        names = [first("TITLE"), first("ARTIST"), first("ALBUM"), first("ALBUMARTIST", "ALBUM ARTIST", "ALBUM_ARTIST", "BAND")]
        trackNumber = first("TRACKNUMBER").map(TrackNumberTag.number(fromText:)) ?? 0
        fields = comments.keys.sorted().filter { SongDetails.Meaning(of: $0) != nil }.flatMap { name in
            (comments[name] ?? []).map { SongDetails.Field(name: name, text: $0) }
        }
    }
}
