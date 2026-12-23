import Foundation

/// A playlist another player wrote: its name and its songs, in the order it keeps them.
///
/// Reads M3U and M3U8, which list one path a line, often below an `#EXTINF` line that says how long the song plays and
/// what it is called, and PLS, which numbers its paths, names and lengths. What the file is called does not matter, only
/// what it holds. Mirrored in Rust as `linux/shared/src/playlist_file.rs`; both halves replay
/// `Fixtures/playlist-file-golden.json`.
public struct PlaylistFile: Equatable, Sendable {

    /// One song of the list: where the other player had it, what it called it and how many seconds it plays. The path is
    /// empty for a song the file names without saying where it is.
    public struct Entry: Equatable, Sendable {
        public let path: String
        public let label: String?
        public let seconds: Int?

        public init(path: String, label: String? = nil, seconds: Int? = nil) {
            self.path = path
            self.label = label
            self.seconds = seconds
        }

        /// The name of the song's file without its extension, and the folder it lies in.
        fileprivate var file: (name: String, folder: String?) {
            let spelled = path.contains("%") ? path.removingPercentEncoding ?? path : path
            let parts = spelled.unicodeScalars.split { $0 == "/" || $0 == "\\" }
                .map { LyricsText.string($0) }
                .filter { $0 != "." && $0 != ".." }
            let folder = parts.dropLast().last.flatMap { $0.hasSuffix(":") ? nil : $0 }
            return (PlaylistFile.withoutExtension(parts.last ?? spelled), folder)
        }
    }

    /// What to call each of `entries` that a library does not have: its label, or its file's name. A name that is only a
    /// number, or that another of the files has too, comes with the folder it lies in: "CD2/01 Intro".
    public static func shownNames(of entries: [Entry]) -> [String] {
        var places: [String: String] = [:]
        var shared: Set<String> = []
        for entry in entries where entry.label == nil {
            let name = entry.file.name
            if let place = places[name], place != entry.path { shared.insert(name) } else { places[name] = entry.path }
        }
        return entries.map { entry in
            if let label = entry.label { return label }
            let (name, folder) = entry.file
            guard let folder, shared.contains(name) || !hasLetters(name) else { return name }
            return "\(folder)/\(name)"
        }
    }

    static func hasLetters(_ name: String) -> Bool {
        name.unicodeScalars.contains(where: \.properties.isAlphabetic)
    }

    public let name: String
    public let entries: [Entry]

    public init(name: String, entries: [Entry]) {
        self.name = name
        self.entries = entries
    }

    /// What the files it reads are called.
    public static let extensions: Set<String> = ["m3u", "m3u8", "pls"]

    /// No list of songs comes near this many bytes, so a file that is larger was picked by mistake.
    public static let largestFile = 16 << 20

    /// Every way to read the file, the likeliest first: one for text in Unicode, which is what players write today, and one
    /// for each code page an older player may have used, because such a file does not say which and only the right one
    /// finds its songs. None when the file is no playlist.
    public static func readings(of data: Data, named fileName: String) -> [PlaylistFile] {
        guard data.count <= largestFile else { return [] }
        return texts(in: [UInt8](data)).compactMap { read($0, from: fileName) }
    }

    /// The list in `text`, or nil for text that is something else: a web page, an XSPF or iTunes library in XML, or JSON.
    private static func read(_ text: String, from fileName: String) -> PlaylistFile? {
        let lines = text.unicodeScalars.split { $0 == "\n" || $0 == "\r" }
            .map { LyricsText.trim(LyricsText.string($0)) }
            .filter { !$0.isEmpty }
        guard let first = lines.first else { return PlaylistFile(name: name(ofFile: fileName), entries: []) }
        guard !first.hasPrefix("<"), !first.hasPrefix("{") else { return nil }
        if dropping("[playlist]", from: first) != nil {
            return PlaylistFile(name: name(ofFile: fileName), entries: numbered(lines))
        }
        let list = listed(lines)
        return PlaylistFile(name: list.name ?? name(ofFile: fileName), entries: list.entries)
    }

    /// The songs of an M3U: each line that is no comment is a path, described by the `#EXTINF` line above it. An `#EXTINF`
    /// that no path follows still names a song, as a player that writes "#1 Crush.mp3" under one means to.
    private static func listed(_ lines: [String]) -> (name: String?, entries: [Entry]) {
        var name: String?
        var entries: [Entry] = []
        var described: (label: String?, seconds: Int?)?
        func settle(_ path: String) {
            if !path.isEmpty || described?.label != nil {
                entries.append(Entry(path: path, label: described?.label, seconds: described?.seconds))
            }
            described = nil
        }
        for line in lines {
            if let info = dropping("#EXTINF:", from: line) {
                settle("")
                described = (label(in: info), seconds(in: info))
            } else if let title = dropping("#PLAYLIST:", from: line) {
                name = title.isEmpty ? name : shortened(title)
            } else if !line.hasPrefix("#") {
                settle(line)
            }
        }
        settle("")
        return (name, entries)
    }

    /// The songs of a PLS: `File1`, `Title1` and `Length1` belong together, whatever order the lines come in.
    private static func numbered(_ lines: [String]) -> [Entry] {
        var paths: [Int: String] = [:], labels: [Int: String] = [:], lengths: [Int: String] = [:]
        for line in lines {
            let sides = line.unicodeScalars.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard sides.count == 2 else { continue }
            let key = LyricsText.trim(LyricsText.string(sides[0])), value = LyricsText.trim(LyricsText.string(sides[1]))
            guard !value.isEmpty else { continue }
            if let number = dropping("File", from: key).flatMap({ Int($0) }) { paths[number] = value }
            if let number = dropping("Title", from: key).flatMap({ Int($0) }) { labels[number] = value }
            if let number = dropping("Length", from: key).flatMap({ Int($0) }) { lengths[number] = value }
        }
        return Set(paths.keys).union(labels.keys).sorted().map { number in
            Entry(path: paths[number] ?? "", label: labels[number], seconds: lengths[number].flatMap(seconds))
        }
    }

    /// What follows the comma that ends the length and its attributes (`215 group="A, B",Artist - Title`), or nil for
    /// nothing. A quotation mark that never closes hides no comma.
    private static func label(in info: String) -> String? {
        let text = Array(info.unicodeScalars)
        var isQuoted = false
        let comma = text.firstIndex { scalar in
            if scalar == "\"" { isQuoted.toggle() }
            return scalar == "," && !isQuoted
        } ?? text.firstIndex(of: ",")
        let label = comma.map { LyricsText.trim(LyricsText.string(text[($0 + 1)...])) } ?? ""
        return label.isEmpty ? nil : label
    }

    /// The whole seconds `text` begins with, or nil for the 0 and -1 that players write when they do not know.
    private static func seconds(in text: String) -> Int? {
        let digits = text.utf8.prefix { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
        return Int(String(decoding: digits, as: UTF8.self)).flatMap { $0 > 0 ? $0 : nil }
    }

    /// `text` without `start`, trimmed, or nil when it begins with something else. Capitals do not matter.
    private static func dropping(_ start: String, from text: String) -> String? {
        let bytes = Array(text.utf8), wanted = Array(start.utf8)
        guard bytes.count >= wanted.count, zip(bytes, wanted).allSatisfy({ lowercased($0) == lowercased($1) }) else { return nil }
        return LyricsText.trim(String(decoding: bytes[wanted.count...], as: UTF8.self))
    }

    private static func lowercased(_ byte: UInt8) -> UInt8 {
        (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte) ? byte + 0x20 : byte
    }

    private static func name(ofFile fileName: String) -> String {
        let name = LyricsText.trim(withoutExtension(fileName))
        return name.isEmpty ? "Playlist" : shortened(name)
    }

    /// A name no longer than a person would give a playlist.
    private static func shortened(_ name: String) -> String {
        LyricsText.string(name.unicodeScalars.prefix(200))
    }

    /// `file` without its extension: two to five letters and digits after the last dot, one of them a letter, so "Mr.
    /// Brightside" and "Vol. 2" keep all of theirs.
    static func withoutExtension(_ file: String) -> String {
        let text = Array(file.unicodeScalars)
        guard let dot = text.lastIndex(of: "."), dot > 0 else { return file }
        let ending = text[(dot + 1)...]
        let isExtension = (2...5).contains(ending.count) && ending.allSatisfy(isLetterOrDigit) && ending.contains(where: isLetter)
        return isExtension ? LyricsText.string(text[..<dot]) : file
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar)
    }

    private static func isLetterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
        isLetter(scalar) || ("0"..."9").contains(scalar)
    }

    /// The file as text in every way it may be meant. Bytes that are no UTF-8 are read in each code page; a file with a zero
    /// byte that no byte order mark explains is no text.
    private static func texts(in bytes: [UInt8]) -> [String] {
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { return [String(decoding: bytes.dropFirst(3), as: UTF8.self)] }
        if bytes.starts(with: [0xFF, 0xFE]) { return [utf16(Array(bytes.dropFirst(2)), high: 1)] }
        if bytes.starts(with: [0xFE, 0xFF]) { return [utf16(Array(bytes.dropFirst(2)), high: 0)] }
        guard !bytes.contains(0) else { return [] }
        if let text = String(validating: bytes, as: UTF8.self) { return [text] }
        return codePages.map { page in
            LyricsText.string(bytes.map { $0 < 0x80 ? Unicode.Scalar($0) : page[Int($0) - 0x80] })
        }
    }

    /// `high` is where the high byte of each pair stands.
    private static func utf16(_ bytes: [UInt8], high: Int) -> String {
        let units = stride(from: 0, to: bytes.count - bytes.count % 2, by: 2).map { at in
            UInt16(bytes[at + high]) << 8 | UInt16(bytes[at + 1 - high])
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// The upper halves of the code pages older players wrote in: Windows in Western Europe, the classic Mac, which iTunes
    /// kept to, and Windows in Cyrillic.
    private static let codePages: [[Unicode.Scalar]] = [
        "€\u{81}‚ƒ„…†‡ˆ‰Š‹Œ\u{8D}Ž\u{8F}\u{90}‘’“”•–—˜™š›œ\u{9D}žŸ\u{A0}¡¢£¤¥¦§¨©ª«¬\u{AD}®¯°±²³´µ¶·¸¹º»¼½¾¿"
            + "ÀÁÂÃÄÅÆÇÈÉÊËÌÍÎÏÐÑÒÓÔÕÖ×ØÙÚÛÜÝÞßàáâãäåæçèéêëìíîïðñòóôõö÷øùúûüýþÿ",
        "ÄÅÇÉÑÖÜáàâäãåçéèêëíìîïñóòôöõúùûü†°¢£§•¶ß®©™´¨≠ÆØ∞±≤≥¥µ∂∑∏π∫ªºΩæø"
            + "¿¡¬√ƒ≈∆«»…\u{A0}ÀÃÕŒœ–—“”‘’÷◊ÿŸ⁄€‹›ﬁﬂ‡·‚„‰ÂÊÁËÈÍÎÏÌÓÔ\u{F8FF}ÒÚÛÙıˆ˜¯˘˙˚¸˝˛ˇ",
        "ЂЃ‚ѓ„…†‡€‰Љ‹ЊЌЋЏђ‘’“”•–—\u{98}™љ›њќћџ\u{A0}ЎўЈ¤Ґ¦§Ё©Є«¬\u{AD}®Ї°±Ііґµ¶·ё№є»јЅѕї"
            + "АБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдежзийклмнопрстуфхцчшщъыьэюя",
    ].map { Array($0.unicodeScalars) }
}
