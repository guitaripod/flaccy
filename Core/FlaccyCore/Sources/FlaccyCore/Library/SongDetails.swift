import Foundation

/// The year and the genres a song's own file states, and what an album shows from those of its songs. Mirrors
/// `linux/shared/src/song_details.rs`.
///
/// The other words of a tag were read from the start, while an album's year and genre came from online sources alone. A
/// library its owner had tagged with care showed neither until a lookup had named them, and never what a lookup did not know.
public struct SongDetails: Sendable, Equatable {

    /// The year the music came out, in four digits, nil when the file names none.
    public var year: String?
    /// The genres, joined with `"; "`, nil when the file names none.
    public var genre: String?

    public init(year: String? = nil, genre: String? = nil) {
        self.year = year
        self.genre = genre
    }

    /// One field of a tag as the file has it. A field that holds several values comes once for each.
    struct Field: Sendable, Equatable {
        let name: String
        var text: String
    }

    /// What a field says for Flaccy. The dates stand in the order they are believed: a reissue carries the year of the music
    /// beside its own.
    enum Meaning: Int {
        case originalDate, date, year, releaseDate, genre

        /// What a field with this name says, whichever format's name it is, or nil for one that says neither a date of the
        /// release nor a genre.
        init?(of name: String) {
            let letters = name.utf8.filter { ![0x20, 0x2D, 0x5F].contains($0) }.map { (0x61...0x7A).contains($0) ? $0 - 0x20 : $0 }
            switch String(decoding: letters, as: UTF8.self) {
            case "ORIGINALDATE", "ORIGINALYEAR", "ORIGINALRELEASEDATE", "ORIGINALRELEASEYEAR", "ORIGDATE", "ORIGYEAR": self = .originalDate
            case "TDOR", "TORY", "TOR": self = .originalDate
            case "DATE", "TDRC", "TYER", "TYE": self = .date
            case "YEAR": self = .year
            case "RELEASEDATE", "TDRL": self = .releaseDate
            case "GENRE", "TCON", "TCO": self = .genre
            default: return nil
            }
        }
    }

    /// The most genres one song is filed under. Longer lists are the keywords of a video.
    private static let mostGenres = 10

    /// The longest name, in characters, that is still a genre and not a sentence.
    private static let longestGenre = 60

    /// What a file states, given every field of its tag in the order of the file.
    static func stated(in fields: [Field]) -> SongDetails {
        let known = fields.compactMap { field in Meaning(of: field.name).map { (meaning: $0, text: field.text) } }
        let dates: [Meaning] = [.originalDate, .date, .year, .releaseDate]
        let texts = dates.lazy.flatMap { date in known.filter { $0.meaning == date } }.map(\.text)
        return SongDetails(
            year: texts.compactMap(year(in:)).first,
            genre: genreText(known.filter { $0.meaning == .genre }.map(\.text))
        )
    }

    private static func year(in text: String) -> String? {
        if case .value(let year) = TrackInfoRules.year(fromText: text) { year } else { nil }
    }

    /// The genres `values` name, each once, without the words that name none.
    private static func genreText(_ values: [String]) -> String? {
        var seen = Set<String>()
        var names: [String] = []
        for name in values.flatMap(Genres.pieces(of:)).flatMap(numbersNamed) where names.count < mostGenres {
            let key = Genres.key(name)
            if name.unicodeScalars.count <= longestGenre, saysSomething(key), seen.insert(key).inserted { names.append(name) }
        }
        return names.isEmpty ? nil : names.joined(separator: "; ")
    }

    /// The names behind one genre. ID3 gives the first 192 a number, and a tag may say `17`, `(17)`, `(17)Hard Rock` or
    /// `(51)(39)`; `((` stands for a bracket that belongs to the name. Files converted from an MP3 carry the numbers into every
    /// other format. `(RX)` and `(CR)` call a song a remix or a cover, which is no genre.
    private static func numbersNamed(_ piece: String) -> [String] {
        var names: [String] = []
        var rest = piece.unicodeScalars[...]
        while rest.first == "(", let end = rest.firstIndex(of: ")") {
            let code = String(rest[rest.index(after: rest.startIndex)..<end])
            guard isNumber(code) || code == "RX" || code == "CR" else { break }
            if let name = name(ofNumber: code) { names.append(name) }
            rest = rest[rest.index(after: end)...].drop { $0.properties.isWhitespace }
        }
        let text = String(rest)
        if isNumber(text) {
            if let name = name(ofNumber: text) { names.append(name) }
        } else if !text.isEmpty {
            names.append(rest.starts(with: "((".unicodeScalars) ? String(rest.dropFirst()) : text)
        }
        return names
    }

    /// What the predefined genre of an M4A says, which iTunes keeps as its number in the list of ID3, counted from one. Two bytes
    /// hold it, whatever a file puts before them.
    static func genreText(ofPredefined bytes: some Collection<UInt8>) -> String? {
        let number = bytes.suffix(2).reduce(0) { $0 << 8 | Int($1) }
        return number > 0 ? String(number - 1) : nil
    }

    private static func isNumber(_ code: String) -> Bool {
        (1...3).contains(code.utf8.count) && code.utf8.allSatisfy { (0x30...0x39).contains($0) }
    }

    private static func name(ofNumber code: String) -> String? {
        Int(code).flatMap { id3Genres.indices.contains($0) ? id3Genres[$0] : nil }
    }

    /// Whether a genre with this key files a song anywhere: a year or another number does not, nor does a word that stands for a
    /// genre nobody chose.
    private static func saysSomething(_ key: String) -> Bool {
        !key.utf8.allSatisfy { (0x30...0x39).contains($0) } && !placeholders.contains(key)
    }

    /// The year an album shows from its songs': the one at least half of those that name a year agree on, the later of two, else
    /// the latest of all, which is when a collection can have come out at the earliest.
    public static func albumYear(of songs: some Sequence<String>) -> String? {
        var votes: [String: Int] = [:]
        for year in songs where !year.isEmpty { votes[year, default: 0] += 1 }
        let naming = votes.values.reduce(0, +)
        return votes.filter { $0.value * 2 >= naming }.keys.max() ?? votes.keys.max()
    }

    /// The genres an album shows from its songs': those at least half of the songs that name one carry, the most common first,
    /// else the most common alone. The spelling and, among equals, the order are those of the first song.
    public static func albumGenre(of songs: some Sequence<String>) -> String? {
        let texts = songs.filter { !$0.isEmpty }
        guard let first = texts.first else { return nil }
        if texts.allSatisfy({ $0 == first }) { return first }
        var votes: [(key: String, name: String, count: Int)] = []
        for piece in texts.flatMap({ $0.unicodeScalars.split(separator: ";", omittingEmptySubsequences: false) }) {
            let name = SmartText.trimmed(String(piece))
            let key = Genres.key(name)
            if let known = votes.firstIndex(where: { $0.key == key }) {
                votes[known].count += 1
            } else {
                votes.append((key, name, 1))
            }
        }
        let ranked = votes.enumerated().sorted { ($1.element.count, $0.offset) < ($0.element.count, $1.offset) }.map(\.element)
        let shared = ranked.prefix { $0.count * 2 >= texts.count }
        return ranked.prefix(max(shared.count, 1)).map(\.name).joined(separator: "; ")
    }

    /// What a ripper, a shop or a video site writes in the genre field when nobody chose a genre, as keys. A file's word alone is
    /// measured against them, never what a person typed or a lookup found.
    static let placeholders: Set<String> = [
        "altro", "andere", "anderes", "autosandvehicles", "autre", "autres", "default", "desconhecido", "desconocido", "divers",
        "education", "entertainment", "filmandanimation", "gaming", "genre", "howtoandstyle", "inconnu", "misc",
        "miscellaneous", "music", "musica", "musik", "musique", "na", "newsandpolitics", "none", "nonprofitsandactivism",
        "null", "other", "otro", "otros", "outro", "outros", "peopleandblogs", "petsandanimals", "scienceandtechnology",
        "sconosciuto", "sonstige", "sonstiges", "sports", "travelandevents", "unbekannt", "unclassifiable", "undefined",
        "unknown", "unknowngenre", "various",
    ]

    /// The genres ID3 gives a number, Winamp's additions included.
    static let id3Genres = [
        "Blues", "Classic Rock", "Country", "Dance", "Disco", "Funk", "Grunge", "Hip-Hop", "Jazz", "Metal", "New Age", "Oldies",
        "Other", "Pop", "R&B", "Rap", "Reggae", "Rock", "Techno", "Industrial", "Alternative", "Ska", "Death Metal", "Pranks",
        "Soundtrack", "Euro-Techno", "Ambient", "Trip-Hop", "Vocal", "Jazz-Funk", "Fusion", "Trance", "Classical",
        "Instrumental", "Acid", "House", "Game", "Sound Clip", "Gospel", "Noise", "Alternative Rock", "Bass", "Soul", "Punk",
        "Space", "Meditative", "Instrumental Pop", "Instrumental Rock", "Ethnic", "Gothic", "Darkwave", "Techno-Industrial",
        "Electronic", "Pop-Folk", "Eurodance", "Dream", "Southern Rock", "Comedy", "Cult", "Gangsta", "Top 40", "Christian Rap",
        "Pop/Funk", "Jungle", "Native American", "Cabaret", "New Wave", "Psychedelic", "Rave", "Show Tunes", "Trailer", "Lo-Fi",
        "Tribal", "Acid Punk", "Acid Jazz", "Polka", "Retro", "Musical", "Rock & Roll", "Hard Rock", "Folk", "Folk-Rock",
        "National Folk", "Swing", "Fast Fusion", "Bebop", "Latin", "Revival", "Celtic", "Bluegrass", "Avant-Garde",
        "Gothic Rock", "Progressive Rock", "Psychedelic Rock", "Symphonic Rock", "Slow Rock", "Big Band", "Chorus",
        "Easy Listening", "Acoustic", "Humour", "Speech", "Chanson", "Opera", "Chamber Music", "Sonata", "Symphony",
        "Booty Bass", "Primus", "Porn Groove", "Satire", "Slow Jam", "Club", "Tango", "Samba", "Folklore", "Ballad",
        "Power Ballad", "Rhythmic Soul", "Freestyle", "Duet", "Punk Rock", "Drum Solo", "A Cappella", "Euro-House", "Dancehall",
        "Goa", "Drum & Bass", "Club-House", "Hardcore", "Terror", "Indie", "Britpop", "Afro-Punk", "Polsk Punk", "Beat",
        "Christian Gangsta Rap", "Heavy Metal", "Black Metal", "Crossover", "Contemporary Christian", "Christian Rock",
        "Merengue", "Salsa", "Thrash Metal", "Anime", "J-Pop", "Synth-Pop", "Abstract", "Art Rock", "Baroque", "Bhangra",
        "Big Beat", "Breakbeat", "Chillout", "Downtempo", "Dub", "EBM", "Eclectic", "Electro", "Electroclash", "Emo",
        "Experimental", "Garage", "Global", "IDM", "Illbient", "Industro-Goth", "Jam Band", "Krautrock", "Leftfield", "Lounge",
        "Math Rock", "New Romantic", "Nu-Breakz", "Post-Punk", "Post-Rock", "Psytrance", "Shoegaze", "Space Rock", "Trop Rock",
        "World Music", "Neoclassical", "Audiobook", "Audio Theatre", "Neue Deutsche Welle", "Podcast", "Indie Rock", "G-Funk",
        "Dubstep", "Garage Rock", "Psybient",
    ]
}
