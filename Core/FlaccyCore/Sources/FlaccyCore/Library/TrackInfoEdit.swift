import Foundation

/// The song details a person can set by hand in Get Info, the same set on every client.
///
/// The bits are stored in the database (`trackEdits.fields`) and read by its trigger, so they never change meaning.
/// Mirrors `track_info::Field` in `linux/shared/src/track_info.rs`.
public struct TrackInfoField: OptionSet, Sendable, Hashable {
    public let rawValue: Int

    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let title = TrackInfoField(rawValue: 1)
    public static let artist = TrackInfoField(rawValue: 2)
    public static let albumTitle = TrackInfoField(rawValue: 4)
    public static let albumArtist = TrackInfoField(rawValue: 8)
    public static let trackNumber = TrackInfoField(rawValue: 16)
    public static let discNumber = TrackInfoField(rawValue: 32)

    public static let all: TrackInfoField = [.title, .artist, .albumTitle, .albumArtist, .trackNumber, .discNumber]
}

/// One song's details as Get Info shows them. `albumArtist` nil files the song under its own artist; `trackNumber`
/// 0 is no place on the release; `discNumber` nil leaves the disc to the folder the file sits in.
public struct TrackInfoValues: Sendable, Equatable {
    public var title: String
    public var artist: String
    public var albumTitle: String
    public var albumArtist: String?
    public var trackNumber: Int
    public var discNumber: Int?

    public init(
        title: String, artist: String, albumTitle: String, albumArtist: String?, trackNumber: Int, discNumber: Int?
    ) {
        self.title = title
        self.artist = artist
        self.albumTitle = albumTitle
        self.albumArtist = albumArtist
        self.trackNumber = trackNumber
        self.discNumber = discNumber
    }
}

/// What a Get Info sheet changes: the fields it sets and their values. A field outside `fields` is left as each song
/// has it, which is how one sheet edits a whole album without flattening every title.
public struct TrackInfoEdit: Sendable, Equatable {
    public var fields: TrackInfoField
    public var values: TrackInfoValues

    public init(fields: TrackInfoField, values: TrackInfoValues) {
        self.fields = fields
        self.values = values
    }

    public var isEmpty: Bool { fields.isEmpty }

    /// The fields where `edited` differs from `original`, carrying the edited values.
    public static func between(_ original: TrackInfoValues, _ edited: TrackInfoValues) -> TrackInfoEdit {
        var fields: TrackInfoField = []
        if original.title != edited.title { fields.insert(.title) }
        if original.artist != edited.artist { fields.insert(.artist) }
        if original.albumTitle != edited.albumTitle { fields.insert(.albumTitle) }
        if original.albumArtist != edited.albumArtist { fields.insert(.albumArtist) }
        if original.trackNumber != edited.trackNumber { fields.insert(.trackNumber) }
        if original.discNumber != edited.discNumber { fields.insert(.discNumber) }
        return TrackInfoEdit(fields: fields, values: edited)
    }

    /// `values` with this edit's fields laid over it.
    public func applied(to values: TrackInfoValues) -> TrackInfoValues {
        var result = values
        if fields.contains(.title) { result.title = self.values.title }
        if fields.contains(.artist) { result.artist = self.values.artist }
        if fields.contains(.albumTitle) { result.albumTitle = self.values.albumTitle }
        if fields.contains(.albumArtist) { result.albumArtist = self.values.albumArtist }
        if fields.contains(.trackNumber) { result.trackNumber = self.values.trackNumber }
        if fields.contains(.discNumber) { result.discNumber = self.values.discNumber }
        return result
    }
}

/// The rules a typed value passes before it reaches the library, shared by every client's sheet.
/// Mirrors `linux/shared/src/track_info.rs`.
public enum TrackInfoRules {

    /// The longest text a field keeps; a pasted page is cut here rather than stored whole.
    public static let maxTextLength = 500
    public static let maxNumber = 999

    /// What a number field holds once typed.
    public enum Number: Sendable, Equatable {
        case none
        case value(Int)
        case invalid
    }

    /// Typed text as the library stores it: whitespace and control characters become spaces, runs of spaces fold
    /// into one, the ends are trimmed and the result stops at `maxTextLength` Unicode scalars. Format characters
    /// such as the joiner inside 👨‍👩‍👧 are text and stay.
    public static func cleanedText(_ raw: String) -> String {
        var scalars = String.UnicodeScalarView()
        var length = 0
        var pendingSpace = false
        for scalar in raw.unicodeScalars {
            if scalar.properties.isWhitespace || scalar.properties.generalCategory == .control {
                pendingSpace = length > 0
                continue
            }
            let needed = pendingSpace ? 2 : 1
            guard length + needed <= maxTextLength else { break }
            if pendingSpace { scalars.append(" ") }
            scalars.append(scalar)
            length += needed
            pendingSpace = false
        }
        return String(scalars)
    }

    /// A track or disc number field: empty is none, `7` or `7/12` is 7, anything else, zero or above `maxNumber`
    /// is invalid. Decimal digits of any script count, so «٧» is 7; a Roman numeral or a fraction does not.
    public static func number(fromText raw: String) -> Number {
        let text = cleanedText(raw)
        guard !text.isEmpty else { return .none }
        let position = text.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        let digits = position.trimmingCharacters(in: .whitespaces)
        guard let value = decimalValue(digits), (1...maxNumber).contains(value) else { return .invalid }
        return .value(value)
    }

    /// The text a number field shows for a stored number: blank for none.
    public static func numberText(_ value: Int?) -> String {
        guard let value, value > 0 else { return "" }
        return String(value)
    }

    /// The release year an album field holds: empty is none, a year from 1000 to 2999 is kept as typed, a date that
    /// starts with one (`1977-05-25`) keeps its year, anything else is invalid.
    public static func year(fromText raw: String) -> YearEntry {
        let text = cleanedText(raw)
        guard !text.isEmpty else { return .none }
        let digits = text.prefix(4)
        let rest = text.dropFirst(4)
        guard digits.count == 4, rest.isEmpty || rest.first == "-" || rest.first == "/" || rest.first == "." else {
            return .invalid
        }
        guard let value = decimalValue(digits), (1000...2999).contains(value) else { return .invalid }
        return .value(String(value))
    }

    /// The number a run of decimal digits spells, in any script, or nil when it is empty, holds anything else or
    /// runs past six digits.
    private static func decimalValue(_ text: some StringProtocol) -> Int? {
        guard !text.isEmpty, text.count <= 6 else { return nil }
        var value = 0
        for character in text {
            guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first,
                  scalar.properties.numericType == .decimal, let digit = scalar.properties.numericValue
            else { return nil }
            value = value * 10 + Int(digit)
        }
        return value
    }

    public enum YearEntry: Sendable, Equatable {
        case none
        case value(String)
        case invalid
    }

    /// The one value every item shares, or nil when they differ, which a sheet shows as «Mixed».
    public static func shared<Value: Equatable>(_ values: [Value]) -> Value? {
        guard let first = values.first, values.allSatisfy({ $0 == first }) else { return nil }
        return first
    }
}
