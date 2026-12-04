import Foundation

/// Remembers the different songs of the person's own that played through to their end, which is what earns the first
/// ask for a rating. One song on repeat is one song, however often it comes round. The list stops growing at the
/// threshold, so it is written at most ``songsBeforeAsking`` times in an install's life.
nonisolated struct ReviewListening {

    /// About an album: enough that the library, the sound and gapless playback have all been heard working.
    static let songsBeforeAsking = 8
    static let finishedSongsKey = "flaccy.review.songsHeardThrough"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var finishedSongs: Int {
        heardThrough.count
    }

    /// Records that the song `title` by `artist` played to its end and answers whether the person has now heard
    /// enough different songs to be asked.
    func noteSongFinished(title: String, artist: String) -> Bool {
        var heard = heardThrough
        guard heard.count < Self.songsBeforeAsking else { return true }
        let song = Self.identity(title: title, artist: artist)
        guard !heard.contains(song) else { return false }
        heard.append(song)
        defaults.set(heard, forKey: Self.finishedSongsKey)
        return heard.count >= Self.songsBeforeAsking
    }

    private var heardThrough: [String] {
        defaults.stringArray(forKey: Self.finishedSongsKey) ?? []
    }

    /// One name for a song whatever file holds it, so the same recording in two formats or two folders counts once.
    private static func identity(title: String, artist: String) -> String {
        [artist, title]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
            .joined(separator: "\u{1F}")
    }
}
