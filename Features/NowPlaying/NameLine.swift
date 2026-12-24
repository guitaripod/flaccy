import CoreGraphics

/// How the artist and the album under a song's title share one line.
nonisolated struct NameLine: Equatable {

    /// The most the artist's name may take.
    var artist: CGFloat
    /// Whether the album stands beside it, whole or in part, with the dash between them.
    var showsAlbum: Bool

    /// Less than this holds no word worth reading.
    static let leastAlbumWidth: CGFloat = 60

    /// Shares `line` between two names and the `dash` between them, all widths being what they want for themselves. Where
    /// they do not fit, the album gives way first, down to two fifths of the line. With `artistFirst`, at the
    /// accessibility text sizes, it gives way altogether before the artist's name is cut, and the dash's room goes to the
    /// artist too.
    static func share(_ line: CGFloat, dash: CGFloat, artist: CGFloat, album: CGFloat, artistFirst: Bool) -> NameLine {
        let room = line - dash
        guard artist + album > room else { return NameLine(artist: artist, showsAlbum: true) }
        let given = max(min(artist, artistFirst ? room : room * 0.6), room - album)
        guard room - given >= min(album, leastAlbumWidth) else { return NameLine(artist: max(min(artist, line), 0), showsAlbum: false) }
        return NameLine(artist: given, showsAlbum: true)
    }
}
