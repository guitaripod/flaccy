import Foundation

/// The Get Info sheet's state on every Apple client: the text in each field, which fields the person has touched,
/// what stops a save and the edit a save applies. One song shows every field; several songs (an album, a selection)
/// hide the title and track number, show a value they share and leave a field they differ in blank as «Mixed», and
/// change only the fields the person typed in. One song also shows where it starts and stops playing. Mirrors `TrackInfoForm` in `linux/shared/src/track_info.rs`.
public struct TrackInfoForm: Sendable, Equatable {

    public enum Problem: Error, Sendable, Equatable {
        case missingTitle
        case missingArtist
        case missingAlbum
        case badTrackNumber
        case badDiscNumber
        case badYear
        case badStart
        case badStop
        case startPastEnd
        case stopPastEnd
        case tooShort
    }

    public let songs: [TrackInfoValues]
    public let originalYear: String?
    public let originalGenre: String?
    public let originalTimes: SongTimes
    /// The song's length in milliseconds, which its start and stop must fall inside; 0 when unknown.
    public let durationMs: Int

    public var title: String { didSet { touched.insert(.title) } }
    public var artist: String { didSet { touched.insert(.artist) } }
    public var albumTitle: String { didSet { touched.insert(.albumTitle) } }
    public var albumArtist: String { didSet { touched.insert(.albumArtist) } }
    public var trackNumber: String { didSet { touched.insert(.trackNumber) } }
    public var discNumber: String { didSet { touched.insert(.discNumber) } }
    public var year: String { didSet { yearTouched = true } }
    public var genre: String { didSet { genreTouched = true } }
    public var startTime: String { didSet { timesTouched = true } }
    public var stopTime: String { didSet { timesTouched = true } }

    public private(set) var touched: TrackInfoField = []
    public private(set) var yearTouched = false
    public private(set) var genreTouched = false
    public private(set) var timesTouched = false

    public init(
        songs: [TrackInfoValues], year: String?, genre: String?, times: SongTimes = SongTimes(), durationMs: Int = 0
    ) {
        self.songs = songs
        originalYear = year.flatMap { $0.isEmpty ? nil : $0 }
        originalGenre = genre.flatMap { $0.isEmpty ? nil : $0 }
        title = TrackInfoRules.shared(songs.map(\.title)) ?? ""
        artist = TrackInfoRules.shared(songs.map(\.artist)) ?? ""
        albumTitle = TrackInfoRules.shared(songs.map(\.albumTitle)) ?? ""
        albumArtist = (TrackInfoRules.shared(songs.map(\.albumArtist)) ?? nil) ?? ""
        trackNumber = TrackInfoRules.numberText(TrackInfoRules.shared(songs.map(\.trackNumber)))
        discNumber = TrackInfoRules.numberText(TrackInfoRules.shared(songs.map(\.discNumber)) ?? nil)
        self.year = originalYear ?? ""
        self.genre = originalGenre ?? ""
        originalTimes = times
        self.durationMs = durationMs
        startTime = times.startMs > 0 ? SongTimes.label(ms: times.startMs) : ""
        stopTime = times.stopMs.map { SongTimes.label(ms: $0) } ?? ""
    }

    public var isSingleSong: Bool { songs.count == 1 }

    /// The fields this sheet shows: a title and track number belong to one song only.
    public var shownFields: TrackInfoField {
        isSingleSong ? .all : [.artist, .albumTitle, .albumArtist, .discNumber]
    }

    /// Whether the songs disagree on a field, so its blank stands for «Mixed» and not for «none».
    public func isMixed(_ field: TrackInfoField) -> Bool {
        switch field {
        case .title: TrackInfoRules.shared(songs.map(\.title)) == nil
        case .artist: TrackInfoRules.shared(songs.map(\.artist)) == nil
        case .albumTitle: TrackInfoRules.shared(songs.map(\.albumTitle)) == nil
        case .albumArtist: TrackInfoRules.shared(songs.map(\.albumArtist)) == nil
        case .trackNumber: TrackInfoRules.shared(songs.map(\.trackNumber)) == nil
        case .discNumber: TrackInfoRules.shared(songs.map(\.discNumber)) == nil
        default: false
        }
    }

    /// Whether any field the sheet shows stands for values the songs disagree on.
    public var hasMixedField: Bool {
        [TrackInfoField.title, .artist, .albumTitle, .albumArtist, .trackNumber, .discNumber]
            .contains { shownFields.contains($0) && isMixed($0) }
    }

    /// The first reason the sheet cannot be saved, in the order the fields appear.
    public var problem: Problem? {
        let fields = touched.intersection(shownFields)
        if fields.contains(.title), TrackInfoRules.cleanedText(title).isEmpty { return .missingTitle }
        if fields.contains(.artist), TrackInfoRules.cleanedText(artist).isEmpty { return .missingArtist }
        if fields.contains(.albumTitle), !isSingleSong, TrackInfoRules.cleanedText(albumTitle).isEmpty { return .missingAlbum }
        if fields.contains(.trackNumber), TrackInfoRules.number(fromText: trackNumber) == .invalid { return .badTrackNumber }
        if fields.contains(.discNumber), TrackInfoRules.number(fromText: discNumber) == .invalid { return .badDiscNumber }
        if yearTouched, TrackInfoRules.year(fromText: year) == .invalid { return .badYear }
        if isSingleSong, timesTouched, case .failure(let problem) = typedTimes { return problem }
        return nil
    }

    /// The times the two fields hold: an empty start plays from the beginning and an empty stop, or one at the
    /// song's very end, plays to the end.
    private var typedTimes: Result<SongTimes, Problem> {
        let start: Int
        if TrackInfoRules.cleanedText(startTime).isEmpty {
            start = 0
        } else if let typed = SongTimes.parse(startTime) {
            start = typed
        } else {
            return .failure(.badStart)
        }
        var stop: Int?
        if !TrackInfoRules.cleanedText(stopTime).isEmpty {
            guard let typed = SongTimes.parse(stopTime) else { return .failure(.badStop) }
            stop = typed
        }
        if durationMs > 0 {
            if let typed = stop, typed > durationMs + 999 { return .failure(.stopPastEnd) }
            if let typed = stop, typed >= durationMs { stop = nil }
            if start >= durationMs { return .failure(.startPastEnd) }
        }
        let times = SongTimes(startMs: start, stopMs: stop)
        guard (stop ?? durationMs) == 0 || (stop ?? durationMs) - start >= SongTimes.minimumLengthMs, times.isValid else {
            return .failure(.tooShort)
        }
        return .success(times)
    }

    /// Where a save makes the song start and stop; nil when that stays as it was.
    public var timesChange: SongTimes? {
        guard isSingleSong, timesTouched, case .success(let times) = typedTimes, times != originalTimes else { return nil }
        return times
    }

    /// The song fields a save writes: the touched ones whose value differs from at least one song's.
    public var edit: TrackInfoEdit {
        let values = TrackInfoValues(
            title: TrackInfoRules.cleanedText(title),
            artist: TrackInfoRules.cleanedText(artist),
            albumTitle: TrackInfoRules.cleanedText(albumTitle),
            albumArtist: Self.optionalText(albumArtist),
            trackNumber: Self.numberValue(trackNumber) ?? 0,
            discNumber: Self.numberValue(discNumber)
        )
        var fields: TrackInfoField = []
        for song in songs {
            fields.formUnion(TrackInfoEdit.between(song, values).fields)
        }
        return TrackInfoEdit(fields: fields.intersection(touched).intersection(shownFields), values: values)
    }

    /// The album year a save writes: `.some(nil)` clears it, nil leaves it.
    public var yearChange: String?? {
        guard yearTouched, case let entry = TrackInfoRules.year(fromText: year), entry != .invalid else { return nil }
        let value: String? = if case .value(let typed) = entry { typed } else { nil }
        return value == originalYear ? nil : .some(value)
    }

    /// The album genre a save writes: `.some(nil)` clears it, nil leaves it.
    public var genreChange: String?? {
        guard genreTouched else { return nil }
        let value = Self.optionalText(genre)
        return value == originalGenre ? nil : .some(value)
    }

    /// Whether saving would change anything.
    public var hasChanges: Bool {
        !edit.isEmpty || yearChange != nil || genreChange != nil || timesChange != nil
    }

    public var canSave: Bool { hasChanges && problem == nil }

    private static func optionalText(_ raw: String) -> String? {
        let text = TrackInfoRules.cleanedText(raw)
        return text.isEmpty ? nil : text
    }

    private static func numberValue(_ raw: String) -> Int? {
        if case .value(let number) = TrackInfoRules.number(fromText: raw) { return number }
        return nil
    }
}
