import Foundation

/// Finds the songs of a playlist another player wrote in this library, where they lie elsewhere, may be in another format
/// and may be spelled another way.
///
/// A song is looked for by its place first: a file of the same name below the same folder. Then by its name: the artist
/// and title that its label gives, in either order because iTunes writes the title first, or that its file and folders
/// give. Last by its file name or title alone, where nothing says it is another's. A song none of them settles is left
/// out and reported, because a wrong song in somebody's playlist is worse than a gap they are told of.
///
/// Mirrored in Rust as `linux/library/src/playlist_matcher.rs`; both halves replay `Fixtures/playlist-file-golden.json`.
public struct PlaylistMatcher: Sendable {

    public struct Song: Sendable {
        /// The file's path below the library folder, or nil for a song that has none, as on a server.
        public let path: String?
        public let title: String
        public let artist: String
        public let album: String
        public let seconds: Double

        public init(path: String?, title: String, artist: String, album: String, seconds: Double) {
            self.path = path
            self.title = title
            self.artist = artist
            self.album = album
            self.seconds = seconds
        }
    }

    /// Two rips or masters of a recording are this many seconds apart at most. A live version or an edit seldom is.
    private static let sameRecording = 10
    /// What two players may make of one file's length.
    private static let sameFile = 3

    private let songs: [Song]
    private let places: [Place?]
    private let artists: [String]
    private var byStem: [String: [Int]] = [:]
    private var byTitle: [String: [Int]] = [:]
    /// Made for the first song whose artist and title are not in the library letter for letter.
    private lazy var shelf = CatalogMatch.Shelf(songs.map { ($0.title, $0.artist) })

    public init(_ songs: [Song]) {
        self.songs = songs
        places = songs.map { $0.path.flatMap(Place.init) }
        artists = songs.map { Self.fold($0.artist) }
        for (index, song) in songs.enumerated() {
            if let place = places[index] { byStem[place.stem, default: []].append(index) }
            byTitle[Self.fold(song.title), default: []].append(index)
        }
    }

    /// For each of `entries`, the index of its song in the list this was made with, or nil for one the library lacks.
    public mutating func songs(for entries: [PlaylistFile.Entry]) -> [Int?] {
        entries.map { song(for: $0) }
    }

    private mutating func song(for entry: PlaylistFile.Entry) -> Int? {
        let readings = Place.readings(of: entry.path)
        for place in readings {
            if let found = song(at: place, for: entry) { return found }
        }
        return song(namedBy: entry, at: readings.last) ?? song(alone: entry, at: readings.last)
    }

    /// The song whose file has the same name, in any format, below the same folder. One folder in common is only enough
    /// when neither the label nor the length speaks against it: every band has a "Greatest Hits" with a "01.mp3", and two
    /// songs that fit one of those as well are no answer.
    private func song(at place: Place, for entry: PlaylistFile.Entry) -> Int? {
        var best: (rank: (Int, Int, Int), index: Int)?
        var isTied = false
        for index in byStem[place.stem] ?? [] {
            guard let own = places[index] else { continue }
            let shared = place.sharedFolders(with: own)
            guard shared > 1 || (shared == 1 && isPlausible(index, for: entry)) else { continue }
            let rank = (-shared, own.name == place.name ? 0 : 1, gap(entry, index) ?? .max)
            if let kept = best, rank >= kept.rank {
                isTied = isTied || (rank == kept.rank && !isSameSong(index, kept.index))
            } else {
                best = (rank, index)
                isTied = false
            }
        }
        return isTied ? nil : best?.index
    }

    private func isSameSong(_ index: Int, _ other: Int) -> Bool {
        Self.fold(songs[index].title) == Self.fold(songs[other].title)
            && CatalogMatch.isSameArtist(songs[index].artist, songs[other].artist)
    }

    /// The song by the artist and title the label gives or, when it gives none the library has, by the ones its file and
    /// folders do. A file name that leaves out the performance the label names is no help: it may be any of several.
    private mutating func song(namedBy entry: PlaylistFile.Entry, at place: Place?) -> Int? {
        let labelled = entry.label.map(Self.credits) ?? []
        if let found = song(creditedAs: labelled, for: entry, at: place) { return found }
        let said = entry.label.map(Self.performances) ?? []
        let filed = (place?.credits ?? []).filter { said.isEmpty || Self.performances(in: $0.title) == said }
        return song(creditedAs: filed, for: entry, at: place)
    }

    /// The song that fits any of `credits` best: one on the album the path names, then one as long as the list says, then
    /// the one spelled most alike. A song spelled the same is looked for first and only passed over for its length.
    private mutating func song(
        creditedAs credits: [Credit], for entry: PlaylistFile.Entry, at place: Place?
    ) -> Int? {
        for credit in credits {
            let ranks = songs(spelledAs: credit).map { index in
                (album(index, place), length(index, entry), index)
            }
            if let (album, length, index) = ranks.min(by: { $0 < $1 }), album == 0 || length < 2 { return index }
        }
        var best: (Int, Int, Int, Int, Int, Int)?
        for credit in credits {
            let performance = Self.performances(in: credit.title)
            for (index, agreement) in shelf.songs(titled: credit.title, by: credit.artist)
            where Self.isMeant(agreement, gap: gap(entry, index)) && Self.performances(in: songs[index].title) == performance {
                let rank = (
                    album(index, place), length(index, entry), -agreement.title.rawValue, -agreement.artist.rawValue,
                    gap(entry, index) ?? .max, index
                )
                if best.map({ rank < $0 }) ?? true { best = rank }
            }
        }
        return best?.5
    }

    /// The songs whose artist and title are those of `credit`, capitals and accents aside. The name that stands in for a
    /// missing one is nobody's.
    private func songs(spelledAs credit: Credit) -> [Int] {
        let artist = Self.fold(credit.artist)
        guard !artist.isEmpty, !artist.hasPrefix("unknown") else { return [] }
        return (byTitle[Self.fold(credit.title)] ?? []).filter { artists[$0] == artist }
    }

    /// 0 for a song on the album the path names, or 1.
    private func album(_ index: Int, _ place: Place?) -> Int {
        place?.names(album: songs[index].album) ?? false ? 0 : 1
    }

    /// 0 for a song as long as the list says, 1 for one that may be, and 2 for one that is not.
    private func length(_ index: Int, _ entry: PlaylistFile.Entry) -> Int {
        let gap = gap(entry, index) ?? Self.sameRecording
        return gap <= Self.sameFile ? 0 : gap <= Self.sameRecording ? 1 : 2
    }

    /// Whether a song that agrees this well is the one meant. The same title by the same artist is. One that is spelled
    /// another way has to be as long, and one that only shares the start of its title is never taken without knowing how
    /// long it is.
    private static func isMeant(_ agreement: CatalogMatch.Agreement, gap: Int?) -> Bool {
        if agreement.title == .written, agreement.artist == .same { return true }
        return gap.map { $0 <= sameRecording } ?? (agreement.title >= .bare)
    }

    /// The words of `title` that say it is another performance than the one on the record, sorted: "Live and Let Die (Live)"
    /// has two. Songs that differ in them are two recordings, whatever their length.
    private static func performances(in title: String) -> [String] {
        Self.fold(title).unicodeScalars
            .split { !LibrarySearch.isAlphanumeric($0) }
            .compactMap { performance[LyricsText.string($0)] }
            .sorted()
    }

    private static let performance: [String: String] = [
        "live": "live", "demo": "demo", "demos": "demo", "acoustic": "acoustic", "unplugged": "acoustic",
        "instrumental": "instrumental", "karaoke": "instrumental", "rehearsal": "rehearsal", "cover": "cover",
        "remix": "mix", "remixed": "mix", "remixes": "mix", "mix": "mix", "reprise": "reprise", "piano": "piano",
        "orchestral": "orchestra", "acapella": "voices", "cappella": "voices",
    ]

    /// The song with this file name where one of the two lies in no folder, or with this title at this length where nobody
    /// says whose it is. Two songs that fit as well are no answer.
    private func song(alone entry: PlaylistFile.Entry, at place: Place?) -> Int? {
        let namesakes = place.map { loose($0, for: entry) } ?? []
        if namesakes.count == 1 { return namesakes[0] }
        for title in entry.label.map(Self.unclaimedTitles) ?? place?.titles ?? [] {
            let alike = (byTitle[Self.fold(title)] ?? []).filter { gap(entry, $0).map { $0 <= Self.sameFile } ?? false }
            guard let first = alike.first else { continue }
            guard alike.allSatisfy({ CatalogMatch.isSameArtist(songs[$0].artist, songs[first].artist) }) else { return nil }
            return alike.min { (gap(entry, $0) ?? .max, $0) < (gap(entry, $1) ?? .max, $1) }
        }
        return nil
    }

    /// The titles `label` gives without an artist: all of it when no dash parts it, or what stands beside the words for a
    /// missing one, as in "Unknown Artist - Prelude".
    private static func unclaimedTitles(in label: String) -> [String] {
        let credits = credits(in: label)
        return credits.isEmpty ? [label] : credits.filter { !CatalogMatch.isSomebody($0.artist) }.map(\.title)
    }

    /// The songs with the name `place` ends in, where the list or the library says nothing of folders. When the library
    /// keeps the file loose, or its name is only a number, it has to carry its title in its name or be as long, since
    /// "01.mp3" may be anybody's.
    private func loose(_ place: Place, for entry: PlaylistFile.Entry) -> [Int] {
        let isBare = place.folders.isEmpty
        let isWorded = PlaylistFile.hasLetters(place.stem)
        let alike = (byStem[place.stem] ?? []).filter { index in
            guard let own = places[index], isPlausible(index, for: entry) else { return false }
            let title = Self.fold(songs[index].title)
            let isNamed = title.unicodeScalars.count > 1 && place.stem.contains(title)
            let isAsLong = gap(entry, index).map { $0 <= Self.sameFile } ?? false
            return (isBare && isWorded) || ((isBare || own.folders.isEmpty) && (isNamed || isAsLong))
        }
        let same = alike.filter { places[$0]?.name == place.name }
        return same.isEmpty ? alike : same
    }

    /// Whether nothing the list says speaks against the song at `index`. The same length speaks for it, whatever its label
    /// is. Short of that the label must not give it to somebody else and, where a length is missing, must name it.
    private func isPlausible(_ index: Int, for entry: PlaylistFile.Entry) -> Bool {
        let gap = gap(entry, index)
        if let gap, gap <= Self.sameFile || gap > Self.sameRecording { return gap <= Self.sameFile }
        guard let label = entry.label else { return true }
        return (gap != nil || Self.fold(label).contains(Self.fold(songs[index].title))) && !isAnothers(index, label)
    }

    /// Whether `label` says that somebody else plays the title of the song at `index`.
    private func isAnothers(_ index: Int, _ label: String) -> Bool {
        let own = songs[index]
        let title = Self.fold(own.title)
        let artists = Self.credits(in: label).filter { Self.fold($0.title) == title }.map(\.artist)
        return CatalogMatch.isSomebody(own.artist) && !artists.isEmpty
            && artists.allSatisfy { CatalogMatch.isSomebody($0) && !CatalogMatch.isSameArtist($0, own.artist) }
    }

    /// How many seconds the list and the library are apart on the length of the song at `index`, where both know it.
    private func gap(_ entry: PlaylistFile.Entry, _ index: Int) -> Int? {
        let seconds = songs[index].seconds
        guard let listed = entry.seconds, seconds.isFinite, seconds >= 1, seconds < 1e9 else { return nil }
        return abs(listed - Int(seconds.rounded()))
    }

    /// `text` as names are compared here: folded, and before that written with whole letters, since a Mac writes the "й" of
    /// a file's name as two.
    private static func fold(_ text: String) -> String {
        SmartText.fold(text.precomposedStringWithCanonicalMapping)
    }

    typealias Credit = (title: String, artist: String)

    /// The titles and artists `text` may give, the likeliest first: "Artist - Title" parted at every dash, and then the
    /// other way round. A part that is only a number says where the song stood on its album, unless too little is left
    /// without it: "Pumpkin Parade - 1979" is a song.
    private static func credits(in text: String) -> [Credit] {
        let written = parts(of: text)
        let worded = written.filter { !$0.utf8.allSatisfy { isDigit($0) || $0 == UInt8(ascii: "-") || $0 == UInt8(ascii: ".") } }
        let parts = worded.count > 1 ? worded : written
        guard parts.count > 1 else { return [] }
        var credits: [Credit] = (1..<min(parts.count, 5)).map { at in
            (title: parts[at...].joined(separator: " - "), artist: parts[..<at].joined(separator: " - "))
        }
        if written.count > 2 { credits.append((title: written[written.count - 1], artist: written[0])) }
        return credits + credits.map { (title: $0.artist, artist: $0.title) }
    }

    /// `text` parted at the dashes that stand between two spaces.
    private static func parts(of text: String) -> [String] {
        var parts: [[Unicode.Scalar]] = [[]]
        let text = Array(text.unicodeScalars)
        var at = 0
        while at < text.count {
            if at + 2 < text.count, text[at] == " ", dashes.contains(text[at + 1]), text[at + 2] == " " {
                parts.append([])
                at += 2
            } else {
                parts[parts.count - 1].append(text[at])
            }
            at += 1
        }
        return parts.map { LyricsText.trim(LyricsText.string($0)) }.filter { !$0.isEmpty }
    }

    private static let dashes: Set<Unicode.Scalar> = ["-", "\u{2013}", "\u{2014}"]

    private static func isDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }

    /// Where a file lies, spelled the same for every computer: its folders from the top down and its name, folded as search
    /// folds text, with `\` read as `/`.
    struct Place: Sendable {

        let folders: [String]
        let name: String
        /// The name without its extension.
        let stem: String

        init?(_ path: String) {
            var parts: [String] = []
            for part in path.unicodeScalars.split(whereSeparator: { $0 == "/" || $0 == "\\" }) {
                switch LyricsText.string(part) {
                case ".": continue
                case "..": _ = parts.popLast()
                case let folder: parts.append(PlaylistMatcher.fold(folder))
                }
            }
            guard let name = parts.popLast(), !name.isEmpty else { return nil }
            folders = parts
            self.name = name
            stem = PlaylistMatcher.fold(PlaylistFile.withoutExtension(name))
        }

        /// The path as it is written, then as the address it may be: "01%20Intro.flac".
        static func readings(of path: String) -> [Place] {
            let address = path.contains("%") ? path.removingPercentEncoding : nil
            return [path, address].compactMap { $0.flatMap(Place.init) }
        }

        /// How many folders above the file are the same, counted from the file up. One that only numbers a disc counts for
        /// nothing by itself, since every set has a "CD1".
        func sharedFolders(with other: Place) -> Int {
            zip(folders.reversed(), other.folders.reversed())
                .prefix { $0 == $1 }
                .count { !Self.isDisc($0.0) }
        }

        private static func isDisc(_ folder: String) -> Bool {
            let letters = folder.unicodeScalars.filter { ("a"..."z").contains($0) || ("0"..."9").contains($0) }
            let word = letters.prefix { ("a"..."z").contains($0) }
            let number = letters.dropFirst(word.count)
            return ["cd", "disc", "disk"].contains(LyricsText.string(word)) && (1...2).contains(number.count)
                && number.allSatisfy { ("0"..."9").contains($0) }
        }

        /// Whether one of the two folders above the file carries the name of `album`.
        func names(album: String) -> Bool {
            let album = PlaylistMatcher.fold(album)
            return !album.isEmpty && folders.suffix(2).contains { $0.contains(album) }
        }

        /// The titles the file's name may give: without the number in front of it, then with it, since "7 Rings" is one.
        var titles: [String] {
            let spaced = stem.contains(" ") ? stem : stem.replacingOccurrences(of: "_", with: " ")
            let bare = Self.withoutTrackNumber(spaced)
            return bare == spaced ? [spaced] : [bare, spaced]
        }

        /// The titles and artists the path may give: its name may hold both, and the artist is often one of the two folders
        /// above it, alone or in front of the album.
        fileprivate var credits: [Credit] {
            let artists = folders.filter { !Self.isDisc($0) }.suffix(2).flatMap { folder -> [String] in
                let parts = PlaylistMatcher.parts(of: folder)
                return parts.count > 1 ? [folder, parts[0]] : [folder]
            }
            return titles.flatMap { title in
                PlaylistMatcher.credits(in: title) + artists.map { (title: title, artist: $0) }
            }
        }

        /// `name` without the number a file is sorted by: "03 ", "03. ", "03 - " or "1-03 ".
        private static func withoutTrackNumber(_ name: String) -> String {
            let text = Array(name.unicodeScalars)
            let isDigit: (Unicode.Scalar) -> Bool = { ("0"..."9").contains($0) }
            let isBreak: (Unicode.Scalar) -> Bool = { " .-_".unicodeScalars.contains($0) }
            var at = text.prefix(while: isDigit).count
            guard (1...3).contains(at) else { return name }
            if at + 1 < text.count, text[at] == "-" || text[at] == ".", isDigit(text[at + 1]) {
                at += 1 + text[(at + 1)...].prefix(while: isDigit).count
            }
            let rest = text[at...].drop(while: isBreak)
            return rest.isEmpty || rest.startIndex == at ? name : LyricsText.string(rest)
        }
    }
}
