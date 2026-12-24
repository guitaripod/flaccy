import FlaccyCore
import Foundation

/// The words of Get Info on the iPhone, iPad and Mac. Linux carries the same English in `linux/src/ui/track_info.rs`.
enum TrackInfoCopy {

    static var menuTitle: String { String(localized: "Get Info") }
    static var songTitle: String { String(localized: "Song Info") }
    static var albumTitle: String { String(localized: "Album Info") }
    static func songsTitle(_ count: Int) -> String { String(localized: "Info for \(count) Songs") }

    static var title: String { String(localized: "Title") }
    static var artist: String { String(localized: "Artist") }
    static var album: String { String(localized: "Album") }
    static var albumArtist: String { String(localized: "Album Artist") }
    static var track: String { String(localized: "Track") }
    static var disc: String { String(localized: "Disc") }
    static var year: String { String(localized: "Year") }
    static var genre: String { String(localized: "Genre") }
    static var start: String { String(localized: "Start", comment: "Get Info: where a song starts playing") }
    static var stop: String { String(localized: "Stop", comment: "Get Info: where a song stops playing") }
    static var end: String { String(localized: "End", comment: "Get Info: a song plays to its end") }

    static var required: String { String(localized: "Required") }
    static var mixed: String { String(localized: "Mixed") }
    static var none: String { String(localized: "None") }
    static var fromFolder: String { String(localized: "From Folder") }

    static var songSection: String { String(localized: "Song") }
    static var detailsSection: String { String(localized: "Details") }
    static var numbersSection: String { String(localized: "Numbers") }
    static var albumSection: String { String(localized: "Album") }
    static var fileSection: String { String(localized: "File") }
    static var playbackSection: String { String(localized: "Playback", comment: "Get Info: the section with a song's start and stop times") }

    static var albumFooter: String { String(localized: "Year and genre belong to the whole album.") }
    static var albumArtistFooter: String {
        String(localized: "Leave Album Artist empty to file each song under its own artist.")
    }
    static var mixedFooter: String {
        String(localized: "A field left empty where the songs differ keeps each song's own value.")
    }
    static var playbackFooter: String {
        String(localized: "The song starts and stops here every time it plays, on every device. Leave both empty to play it whole.")
    }
    static var editedFooter: String {
        String(localized: "The details you set here stay when the file changes or the library is scanned again.")
    }

    static var format: String { String(localized: "Format") }
    static var length: String { String(localized: "Length") }
    static var size: String { String(localized: "Size") }
    static var plays: String { String(localized: "Plays") }
    static var added: String { String(localized: "Added") }
    static var lastPlayed: String { String(localized: "Last Played") }
    static var location: String { String(localized: "Location") }
    static func onServer(_ name: String) -> String { String(localized: "On \(name)") }
    static var never: String { String(localized: "Never") }

    static var save: String { String(localized: "Save") }
    static var revert: String { String(localized: "Revert to Original Details") }
    static var revertFileQuestion: String { String(localized: "Go Back to the File's Details?") }
    static var revertServerQuestion: String { String(localized: "Go Back to the Server's Details?") }
    static var revertMessage: String {
        String(localized: "Every detail you set by hand on these songs is undone.")
    }
    static var revertButton: String { String(localized: "Revert") }
    static var discardQuestion: String { String(localized: "Discard Your Changes?") }
    static var discard: String { String(localized: "Discard Changes") }
    static var keepEditing: String { String(localized: "Keep Editing") }
    static var saved: String { String(localized: "Saved") }
    static var reverted: String { String(localized: "Original details restored") }

    nonisolated static func saveTagFailures(_ failures: [TrackInfoService.TagWriteFailure]) -> String {
        let names = tagNames(failures)
        let reasons = tagReasons(failures)
        return String(localized: "Saved, but couldn't update tags in \(names) \u{2014} \(reasons). The change is in Flaccy only.")
    }

    nonisolated static func revertTagFailures(_ failures: [TrackInfoService.TagWriteFailure]) -> String {
        let names = tagNames(failures)
        let reasons = tagReasons(failures)
        return String(localized: "Original details restored, but couldn't update tags in \(names) \u{2014} \(reasons). The change is in Flaccy only.")
    }

    /// How many of the files that took no tags a message names.
    private nonisolated static let filesNamed = 2

    /// The first files by name: an album on a drive that takes no writing fails as a whole.
    private nonisolated static func tagNames(_ failures: [TrackInfoService.TagWriteFailure]) -> String {
        let names = failures.prefix(filesNamed).map(\.name)
        return (failures.count > names.count ? names + ["\u{2026}"] : names).joined(separator: ", ")
    }

    /// Why they took none, each reason once.
    private nonisolated static func tagReasons(_ failures: [TrackInfoService.TagWriteFailure]) -> String {
        var said = Set<String>()
        return failures.map(\.reason).filter { said.insert($0).inserted }.joined(separator: "; ")
    }

    static func saveFailed(_ reason: String) -> String {
        String(localized: "Couldn't save the details \u{2014} \(reason.withoutFullStop). Nothing was changed; try again.")
    }

    static func openFailed(_ reason: String) -> String {
        String(localized: "Couldn't open Get Info \u{2014} \(reason.withoutFullStop). Rescan the library in Settings, then try again.")
    }

    static func problem(_ problem: TrackInfoForm.Problem) -> String {
        switch problem {
        case .missingTitle: String(localized: "A song needs a title.")
        case .missingArtist: String(localized: "A song needs an artist.")
        case .missingAlbum: String(localized: "An album needs a title.")
        case .badTrackNumber: String(localized: "Track must be a number from 1 to 999.")
        case .badDiscNumber: String(localized: "Disc must be a number from 1 to 999.")
        case .badYear: String(localized: "Year must be four digits, like 1977.")
        case .badStart: String(localized: "Start must be a time like 0:30 or 1:05.5.")
        case .badStop: String(localized: "Stop must be a time like 3:20 or 3:20.5.")
        case .startPastEnd: String(localized: "Start must come before the song ends.")
        case .stopPastEnd: String(localized: "Stop can't be after the song ends.")
        case .tooShort: String(localized: "Leave at least a second between Start and Stop.")
        }
    }

    /// Whether a problem belongs to the start and stop fields rather than the song's details.
    static func isTimesProblem(_ problem: TrackInfoForm.Problem) -> Bool {
        [.badStart, .badStop, .startPastEnd, .stopPastEnd, .tooShort].contains(problem)
    }

    /// The sheet's title: one song, one album, or a number of songs from several albums.
    static func sheetTitle(songs: Int, isAlbum: Bool) -> String {
        if songs == 1 { return songTitle }
        return isAlbum ? albumTitle : songsTitle(songs)
    }
}
