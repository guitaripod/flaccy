import FlaccyCore
import Foundation

/// The words of smart playlists on the iPhone, iPad and Mac: the editor's fields and choices, a playlist's rules read
/// back as one line, and its page. Linux carries the same English in `linux/src/ui/smart_playlists.rs`.
enum SmartPlaylistCopy {

    static var newSmartPlaylist: String { String(localized: "New Smart Playlist") }
    static var newSmartPlaylistMenu: String { String(localized: "New Smart Playlist…") }
    static var editTitle: String { String(localized: "Edit Smart Playlist") }
    static var smartPlaylist: String { String(localized: "Smart Playlist") }
    static var create: String { String(localized: "Create") }
    static var save: String { String(localized: "Save") }
    static var name: String { String(localized: "Name") }
    static var namePlaceholder: String { String(localized: "Smart playlist name") }
    static var rules: String { String(localized: "Rules") }
    static var addRule: String { String(localized: "Add Rule") }
    static var removeRule: String { String(localized: "Remove Rule") }
    static var matchAll: String { String(localized: "Match all of the rules") }
    static var matchAny: String { String(localized: "Match any of the rules") }
    static var limit: String { String(localized: "Limit") }
    static var limitTo: String { String(localized: "Keep only some of the songs") }
    static var keep: String { String(localized: "Keep") }
    static var pickedBy: String { String(localized: "Picked by") }
    static var textPlaceholder: String { String(localized: "Text") }
    static var numberPlaceholder: String { String(localized: "Number") }
    static var to: String { String(localized: "to") }
    static var rulesFooter: String {
        String(localized: "The playlist keeps itself up to date as you play, love, edit and add music.")
    }
    static var deviceFooter: String {
        String(localized: "Smart playlists stay on this device; Flaccy Server does not sync them.")
    }

    static var editRules: String { String(localized: "Edit Rules") }
    static var editRulesMenu: String { String(localized: "Edit Rules…") }
    static var saveAsPlaylist: String { String(localized: "Save as Playlist…") }
    static var deleteMenu: String { String(localized: "Delete Smart Playlist…") }
    static var deleteTitle: String { String(localized: "Delete Smart Playlist?") }
    static func deleteMessage(_ name: String) -> String {
        String(localized: "\u{201C}\(name)\u{201D} goes; its songs stay in your library.")
    }
    static var noSongs: String { String(localized: "No Songs Match") }
    static var noSongsMessage: String {
        String(localized: "Songs that match the rules appear here as soon as the library has them.")
    }
    static func nothingToPlay(_ name: String) -> String {
        String(localized: "No songs match \u{201C}\(name)\u{201D} right now")
    }
    static func saveFailed(_ name: String) -> String { String(localized: "Couldn't save \u{201C}\(name)\u{201D}") }
    static func deleteFailed(_ name: String) -> String { String(localized: "Couldn't delete \u{201C}\(name)\u{201D}") }
    static var checking: String { String(localized: "Counting songs…") }

    /// "24 songs · 1 h 42 min", or that nothing matches.
    static func size(songs: Int, seconds: Double) -> String {
        guard songs > 0 else { return String(localized: "No songs match") }
        return [HomeCopy.songCount(songs), HomeCopy.duration(seconds)].joinedByDots()
    }

    /// The list row's second line: "Smart · 24 songs · 1 h 42 min".
    static func rowSummary(songs: Int, seconds: Double) -> String {
        String(localized: "Smart · \(size(songs: songs, seconds: seconds))").dotsKept
    }

    static func field(_ field: SmartField) -> String {
        switch field {
        case .title: String(localized: "Title")
        case .artist: String(localized: "Artist")
        case .album: String(localized: "Album")
        case .albumArtist: String(localized: "Album Artist")
        case .genre: String(localized: "Genre")
        case .year: String(localized: "Year")
        case .plays: String(localized: "Plays")
        case .duration: String(localized: "Length (minutes)")
        case .dateAdded: String(localized: "Date Added")
        case .lastPlayed: String(localized: "Last Played")
        case .loved: String(localized: "Loved")
        case .lossless: String(localized: "Lossless")
        }
    }

    /// An operator as the editor's menu names it.
    static func op(_ op: SmartOperator) -> String {
        switch op {
        case .contains: String(localized: "contains")
        case .doesNotContain: String(localized: "does not contain")
        case .is: String(localized: "is")
        case .isNot: String(localized: "is not")
        case .beginsWith: String(localized: "begins with")
        case .endsWith: String(localized: "ends with")
        case .greaterThan: String(localized: "is greater than")
        case .lessThan: String(localized: "is less than")
        case .between: String(localized: "is in the range")
        case .inTheLast: String(localized: "is in the last")
        case .notInTheLast: String(localized: "is not in the last")
        case .isTrue: String(localized: "yes")
        case .isFalse: String(localized: "no")
        }
    }

    static func unit(_ unit: SmartDateUnit) -> String {
        switch unit {
        case .days: String(localized: "days")
        case .weeks: String(localized: "weeks")
        case .months: String(localized: "months")
        }
    }

    static func limitUnit(_ unit: SmartLimitUnit) -> String {
        switch unit {
        case .songs: String(localized: "songs")
        case .minutes: String(localized: "minutes")
        case .hours: String(localized: "hours")
        }
    }

    static func selection(_ selection: SmartSelection) -> String {
        switch selection {
        case .random: String(localized: "Random")
        case .title: String(localized: "Title")
        case .album: String(localized: "Album")
        case .artist: String(localized: "Artist")
        case .mostPlayed: String(localized: "Most Played")
        case .leastPlayed: String(localized: "Least Played")
        case .recentlyAdded: String(localized: "Most Recently Added")
        case .recentlyPlayed: String(localized: "Most Recently Played")
        case .leastRecentlyPlayed: String(localized: "Least Recently Played")
        }
    }

    /// Why the editor cannot save yet.
    static func problem(_ problem: SmartPlaylistForm.Problem) -> String {
        switch problem {
        case .missingName: String(localized: "Name the playlist.")
        case .missingText(let row): String(localized: "Rule \(row + 1) needs some text.")
        case .badNumber(let row): String(localized: "Rule \(row + 1) needs a whole number.")
        case .badLimit: String(localized: "The limit needs a number of 1 or more.")
        }
    }

    /// The rules as one line under the playlist's name: "Genre contains “Rock” and Year is 1990 to 1999 · 25 songs,
    /// Most Played".
    static func summary(_ rules: SmartPlaylistRules) -> String {
        let parts = rules.conditions.map(condition)
        var text: String
        switch (parts.count, rules.match) {
        case (0, _): text = String(localized: "Every song")
        case (1, _): text = parts[0]
        case (_, .all): text = parts.joined(separator: String(localized: " and "))
        case (_, .any): text = parts.joined(separator: String(localized: " or "))
        }
        if let limit = rules.limit {
            text = [text, String(localized: "\(limitAmount(limit)), picked by \(selection(limit.by))")].joinedByDots()
        }
        return text
    }

    private static func limitAmount(_ limit: SmartLimit) -> String {
        switch limit.unit {
        case .songs: HomeCopy.songCount(limit.count)
        case .minutes: String(localized: "\(limit.count) min")
        case .hours: String(localized: "\(limit.count) hours")
        }
    }

    /// One rule as a phrase: "Artist contains “Björk”", "Year is 1990 to 1999", "Date Added is in the last 2 weeks",
    /// "Loved".
    static func condition(_ condition: SmartCondition) -> String {
        let field = Self.field(condition.field)
        switch condition.field.kind {
        case .text:
            let text = condition.text ?? ""
            switch condition.op {
            case .is where text.isEmpty: return String(localized: "\(field) is empty")
            case .isNot where text.isEmpty: return String(localized: "\(field) is not empty")
            case .contains: return String(localized: "\(field) contains \u{201C}\(text)\u{201D}")
            case .doesNotContain: return String(localized: "\(field) does not contain \u{201C}\(text)\u{201D}")
            case .isNot: return String(localized: "\(field) is not \u{201C}\(text)\u{201D}")
            case .beginsWith: return String(localized: "\(field) begins with \u{201C}\(text)\u{201D}")
            case .endsWith: return String(localized: "\(field) ends with \u{201C}\(text)\u{201D}")
            default: return String(localized: "\(field) is \u{201C}\(text)\u{201D}")
            }
        case .number:
            let low = whole(condition.number)
            let high = whole(condition.upper)
            if condition.field == .duration {
                let name = String(localized: "Length")
                switch condition.op {
                case .between: return String(localized: "\(name) is \(low) to \(high) min")
                case .isNot: return String(localized: "\(name) is not \(low) min")
                case .greaterThan: return String(localized: "\(name) is over \(low) min")
                case .lessThan: return String(localized: "\(name) is under \(low) min")
                default: return String(localized: "\(name) is \(low) min")
                }
            }
            let number = condition.field == .year ? String(low) : low.formatted()
            switch condition.op {
            case .between:
                let upper = condition.field == .year ? String(high) : high.formatted()
                return String(localized: "\(field) is \(number) to \(upper)")
            case .isNot: return String(localized: "\(field) is not \(number)")
            case .greaterThan: return String(localized: "\(field) is greater than \(number)")
            case .lessThan: return String(localized: "\(field) is less than \(number)")
            default: return String(localized: "\(field) is \(number)")
            }
        case .date:
            let period = period(whole(condition.number), unit: condition.unit ?? .days)
            return condition.op == .notInTheLast
                ? String(localized: "\(field) is not in the last \(period)")
                : String(localized: "\(field) is in the last \(period)")
        case .flag:
            switch (condition.field, condition.op) {
            case (.loved, .isTrue): return String(localized: "Loved")
            case (.loved, _): return String(localized: "Not loved")
            case (_, .isTrue): return String(localized: "Lossless")
            default: return String(localized: "Not lossless")
            }
        }
    }

    private static func period(_ count: Int, unit: SmartDateUnit) -> String {
        switch unit {
        case .days: String(localized: "\(count) days")
        case .weeks: String(localized: "\(count) weeks")
        case .months: String(localized: "\(count) months")
        }
    }

    private static func whole(_ value: Double?) -> Int {
        Int(value ?? 0)
    }
}
