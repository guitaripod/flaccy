import FlaccyCore
import Foundation

/// The one sentence every client shows when an import finishes, built from the
/// same outcome so iOS and macOS never describe the same result differently.
/// Mirrored for Linux by `import_plan::report` in `linux/shared`.
enum ImportOutcomeCopy {

    struct Report {
        let parts: [String]
        let isFailure: Bool
        let isNoOp: Bool
        var deadEnd: DeadEnd? = nil

        /// The whole report as the one line of a toast.
        var message: String { parts.joined(separator: " · ") }
        /// The same report with a line for each part, where there is room to read it.
        var reason: String { parts.joined(separator: "\n") }
        var isDeadEnd: Bool { deadEnd != nil }
    }

    /// Why nothing came in of a pick that held nothing the library already had. The person is left with no music from
    /// it, so the client says what kept it out and offers the ways in that still work.
    enum DeadEnd {
        case nothingToAdd
        case notCopied
        case noSpace
    }

    static var scanning: String {
        String(localized: "Looking for music…")
    }

    static func progress(_ progress: LibraryImportProgress) -> String {
        switch progress {
        case .scanning:
            return scanning
        case .copying(let done, let total):
            return String(localized: "Copying \(LibraryLoadPhaseCopy.number(done)) of \(LibraryLoadPhaseCopy.number(total))…")
        }
    }

    static func report(_ outcome: LibraryImportOutcome) -> Report {
        if let shortfall = outcome.shortfall { return shortfallReport(shortfall) }
        let counted = outcome.imported > 0 || outcome.skipped > 0 || outcome.failed > 0
        guard counted || outcome.replaced > 0 || outcome.stopped > 0 else {
            guard outcome.lyrics == 0 else { return lyricsReport(outcome) }
            return passedOverReport(outcome)
        }
        var parts: [String] = []
        var isFailure = false
        var isNoOp = outcome.replaced == 0 && outcome.imported == 0
        if counted {
            let report = outcome.replaced > 0 && outcome.imported == 0 && outcome.failed > 0
                ? Report(parts: [String(localized: "\(outcome.failed) failed to copy")], isFailure: true, isNoOp: false)
                : countedReport(outcome)
            parts += report.parts
            isFailure = report.isFailure
            isNoOp = isNoOp && report.isNoOp
        }
        if outcome.replaced > 0 {
            parts.append(String(localized: "\(outcome.replaced) songs replaced with newer versions"))
        }
        if outcome.stopped > 0 {
            parts.append(stoppedNote(outcome.stopped))
        }
        if outcome.failed > 0, let failure = outcome.failure { parts.append(failureNote(failure)) }
        parts += passedOverNotes(outcome)
        return Report(parts: parts, isFailure: isFailure, isNoOp: isNoOp, deadEnd: deadEnd(ofFailed: outcome))
    }

    /// Every song failed and nothing else came of the pick.
    private static func deadEnd(ofFailed outcome: LibraryImportOutcome) -> DeadEnd? {
        guard outcome.failed > 0, outcome.imported == 0, outcome.replaced == 0, outcome.skipped == 0,
              outcome.stopped == 0, outcome.lyrics == 0
        else { return nil }
        return outcome.failure == .noSpace ? .noSpace : .notCopied
    }

    /// What kept the songs that failed from being copied, and what to do about it.
    private static func failureNote(_ failure: ImportFailure) -> String {
        switch failure {
        case .noSpace:
            String(localized: "The space ran out. Free some up, then add the same songs again.")
        case .unreachable:
            String(localized: "The iCloud folder, network share or drive they are on didn't answer. Check the connection, then add the same songs again.")
        case .missing:
            String(localized: "They aren't where they were. Connect the drive or share they are on, or find where they moved to, then add them again.")
        case .other(let reason):
            String(localized: "\(reason) Add the same songs again to try once more.")
        }
    }

    private static func shortfallReport(_ shortfall: StorageShortfall) -> Report {
        let needed = ByteCountFormatter.string(fromByteCount: shortfall.needed, countStyle: .file)
        let available = ByteCountFormatter.string(fromByteCount: shortfall.available, countStyle: .file)
        return Report(
            parts: [
                String(localized: "Not enough space — this import needs \(needed), only \(available) is free."),
                String(localized: "Free up some space or add fewer songs, then try again."),
            ],
            isFailure: true, isNoOp: false, deadEnd: .noSpace
        )
    }

    private static func countedReport(_ outcome: LibraryImportOutcome) -> Report {
        switch (outcome.imported, outcome.skipped, outcome.failed) {
        case (0, 0, 0):
            return Report(parts: [noMusicFound], isFailure: false, isNoOp: true)
        case (0, let skipped, 0):
            return Report(
                parts: [skipped == 1
                    ? String(localized: "Already in your library.")
                    : String(localized: "All \(skipped) items are already in your library.")],
                isFailure: false, isNoOp: true
            )
        case (0, _, _):
            return Report(parts: [String(localized: "Import failed — the files couldn't be copied.")], isFailure: true, isNoOp: false)
        case (let imported, 0, 0):
            return Report(parts: [String(localized: "Imported \(imported) items")], isFailure: false, isNoOp: false)
        case (let imported, let skipped, 0):
            return Report(parts: [String(localized: "Imported \(imported), \(skipped) already in your library")], isFailure: false, isNoOp: false)
        case (let imported, _, let failed):
            return Report(parts: [String(localized: "Imported \(imported), \(failed) failed to copy")], isFailure: true, isNoOp: false)
        }
    }

    /// Nothing but lyrics came in: sidecars for songs already in the library, which is a pick that worked.
    private static func lyricsReport(_ outcome: LibraryImportOutcome) -> Report {
        let added = outcome.lyrics == 1
            ? String(localized: "Added 1 lyrics file")
            : String(localized: "Added \(outcome.lyrics) lyrics files")
        return Report(parts: [added] + passedOverNotes(outcome), isFailure: false, isNoOp: false)
    }

    /// The pick held no music this app can take, so the report leads with why: formats it cannot play, music still
    /// inside a zip, or nothing that looks like music at all.
    private static func passedOverReport(_ outcome: LibraryImportOutcome) -> Report {
        let unplayable = outcome.unplayable.values.reduce(0, +)
        var parts: [String] = []
        if unplayable > 0 {
            let formats = formatNames(outcome.unplayable).formatted(.list(type: .or))
            parts.append(unplayable == 1
                ? String(localized: "Flaccy can't play \(formats) files, so this one wasn't added.")
                : String(localized: "Flaccy can't play \(formats) files, so these \(unplayable) weren't added."))
        }
        let protected = outcome.unplayable[ImportPlan.protectedExtension] ?? 0
        if protected > 0 { parts.append(protectedNote) }
        if unplayable > protected { parts.append(String(localized: "Once converted to FLAC or MP3, this music plays in Flaccy.")) }
        if outcome.archives > 0 {
            parts.append(unplayable > 0 ? archiveNote(outcome.archives) : archiveLead(outcome.archives))
        }
        if parts.isEmpty { parts.append(noMusicFound) }
        return Report(parts: parts, isFailure: false, isNoOp: true, deadEnd: .nothingToAdd)
    }

    private static func passedOverNotes(_ outcome: LibraryImportOutcome) -> [String] {
        var notes: [String] = []
        let unplayable = outcome.unplayable.values.reduce(0, +)
        if unplayable > 0 {
            let formats = formatNames(outcome.unplayable).formatted(.list(type: .and))
            notes.append(unplayable == 1
                ? String(localized: "1 \(formats) file wasn't added: Flaccy can't play it.")
                : String(localized: "\(unplayable) \(formats) files weren't added: Flaccy can't play them."))
        }
        if outcome.unplayable[ImportPlan.protectedExtension] != nil { notes.append(protectedNote) }
        if outcome.archives > 0 { notes.append(archiveNote(outcome.archives)) }
        return notes
    }

    /// Why protected iTunes Store purchases stay out, after the sentence that counts them.
    private static var protectedNote: String {
        String(localized: "M4P songs are iTunes Store purchases that only Apple's Music app can play.")
    }

    private static var noMusicFound: String {
        String(localized: "No music found there. Flaccy adds \(playableFormats) files.")
    }

    /// The formats this device plays as a sentence lists them, so none is promised where the system cannot decode it.
    nonisolated static var playableFormats: String {
        SongAsset.formatNames.formatted(.list(type: .and))
    }

    private static func archiveLead(_ count: Int) -> String {
        #if os(macOS)
        count == 1
            ? String(localized: "The music there is in a zip archive. Double-click it in the Finder to unzip it, then add the folder it makes.")
            : String(localized: "The music there is in \(count) zip archives. Double-click each in the Finder to unzip it, then add the folders they make.")
        #else
        count == 1
            ? String(localized: "The music there is in a zip archive. Tap it in the Files app to unzip it, then add the folder it makes.")
            : String(localized: "The music there is in \(count) zip archives. Tap each in the Files app to unzip it, then add the folders they make.")
        #endif
    }

    private static func archiveNote(_ count: Int) -> String {
        count == 1
            ? String(localized: "1 zip archive wasn't opened: unzip it first.")
            : String(localized: "\(count) zip archives weren't opened: unzip them first.")
    }

    private static func stoppedNote(_ count: Int) -> String {
        count == 1
            ? String(localized: "Stopped with 1 song left. Add the same songs again to finish.")
            : String(localized: "Stopped with \(count) songs left. Add the same songs again to finish.")
    }

    /// The extensions as people see them on their files, in a stable order.
    private static func formatNames(_ unplayable: [String: Int]) -> [String] {
        unplayable.keys.sorted().map { $0.uppercased() }
    }
}
