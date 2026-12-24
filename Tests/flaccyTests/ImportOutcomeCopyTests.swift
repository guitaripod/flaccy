import FlaccyCore
import Foundation
import Testing
@testable import flaccy

/// The English sentences, mirrored word for word by `import_plan::report` in `linux/shared` apart from the formats
/// Linux plays, how it says to unpack a zip and that no iCloud folder reaches it.
@MainActor
struct ImportOutcomeCopyTests {

    private func outcome(
        imported: Int = 0, skipped: Int = 0, failed: Int = 0, failure: ImportFailure? = nil, replaced: Int = 0,
        unplayable: [String: Int] = [:], archives: Int = 0, stopped: Int = 0, lyrics: Int = 0
    ) -> LibraryImportOutcome {
        LibraryImportOutcome(
            imported: imported, skipped: skipped, failed: failed, failure: failure, replaced: replaced,
            unplayable: unplayable, archives: archives, stopped: stopped, lyrics: lyrics
        )
    }

    @Test func aPickOfOnlyLyricsSaysTheyWereAdded() {
        let report = ImportOutcomeCopy.report(outcome(lyrics: 3))
        #expect(report.message == "Added 3 lyrics files".dotsKept)
        #expect(!report.isDeadEnd && !report.isNoOp)
        #expect(ImportOutcomeCopy.report(outcome(unplayable: ["wma": 2], lyrics: 1)).message
            == "Added 1 lyrics file · 2 WMA files weren't added: Flaccy can't play them.".dotsKept)
    }

    @Test func aFailureBesideReplacementsCountsTheFailuresAlone() {
        let report = ImportOutcomeCopy.report(outcome(skipped: 1, failed: 1, replaced: 2))
        #expect(report.message == "1 failed to copy · 2 songs replaced with newer versions".dotsKept)
        #expect(report.isFailure)
    }

    @Test func aPickWithNoMusicSaysWhatFlaccyAdds() {
        let report = ImportOutcomeCopy.report(.empty)
        #expect(report.message == (SongAsset.playsOgg
            ? "No music found there. Flaccy adds FLAC, ALAC, MP3, AAC, Ogg, Opus, WAV, and AIFF files."
            : "No music found there. Flaccy adds FLAC, ALAC, MP3, AAC, WAV, and AIFF files."))
        #expect(report.isDeadEnd && report.isNoOp && !report.isFailure)
    }

    @Test func aPickInFormatsFlaccyCannotPlayNamesThem() {
        #expect(ImportOutcomeCopy.report(outcome(unplayable: ["wma": 1])).message
            == "Flaccy can't play WMA files, so this one wasn't added. · Once converted to FLAC or MP3, this music plays in Flaccy.".dotsKept)
        let several = ImportOutcomeCopy.report(outcome(unplayable: ["wv": 2, "ape": 3, "dsf": 9]))
        #expect(several.message
            == "Flaccy can't play APE, DSF, or WV files, so these 14 weren't added. · Once converted to FLAC or MP3, this music plays in Flaccy.".dotsKept)
        #expect(several.deadEnd == .nothingToAdd)
    }

    @Test func aProtectedPurchaseIsNotSaidToPlayOnceConverted() {
        #expect(ImportOutcomeCopy.report(outcome(unplayable: ["m4p": 2])).message
            == "Flaccy can't play M4P files, so these 2 weren't added. · M4P songs are iTunes Store purchases that only Apple's Music app can play.".dotsKept)
    }

    @Test func musicInsideAZipSaysToUnzipItInFiles() {
        #expect(ImportOutcomeCopy.report(outcome(archives: 1)).message
            == "The music there is in a zip archive. Tap it in the Files app to unzip it, then add the folder it makes.")
        #expect(ImportOutcomeCopy.report(outcome(archives: 3)).message
            == "The music there is in 3 zip archives. Tap each in the Files app to unzip it, then add the folders they make.".dotsKept)
        #expect(ImportOutcomeCopy.report(outcome(unplayable: ["wma": 2], archives: 1)).message
            == "Flaccy can't play WMA files, so these 2 weren't added. · Once converted to FLAC or MP3, this music plays in Flaccy. · 1 zip archive wasn't opened: unzip it first.".dotsKept)
    }

    @Test func whatWasPassedOverFollowsWhatCameIn() {
        let report = ImportOutcomeCopy.report(outcome(imported: 12, unplayable: ["ape": 1, "wv": 3], archives: 2))
        #expect(report.message
            == "Imported 12 items · 4 APE and WV files weren't added: Flaccy can't play them. · 2 zip archives weren't opened: unzip them first.".dotsKept)
        #expect(!report.isDeadEnd && !report.isNoOp)
        #expect(ImportOutcomeCopy.report(outcome(skipped: 1, unplayable: ["wma": 1])).message
            == "Already in your library. · 1 WMA file wasn't added: Flaccy can't play it.".dotsKept)
    }

    @Test func songsAlreadyThereAreNotADeadEnd() {
        #expect(!ImportOutcomeCopy.report(outcome(skipped: 4)).isDeadEnd)
        #expect(!ImportOutcomeCopy.report(outcome(skipped: 4, failed: 2, failure: .unreachable)).isDeadEnd)
        #expect(!ImportOutcomeCopy.report(outcome(imported: 1, failed: 2, failure: .noSpace)).isDeadEnd)
        #expect(!ImportOutcomeCopy.report(outcome(failed: 2, failure: .unreachable, stopped: 3)).isDeadEnd)
    }

    @Test func anImportThatDoesNotFitSaysHowToMakeItFit() {
        let report = ImportOutcomeCopy.report(LibraryImportOutcome(
            imported: 0, skipped: 0, failed: 0, shortfall: StorageShortfall(needed: 12_000_000_000, available: 3_000_000_000)
        ))
        #expect(report.message
            == "Not enough space — this import needs 12 GB, only 3 GB is free. · Free up some space or add fewer songs, then try again.".dotsKept)
        #expect(report.isFailure && report.deadEnd == .noSpace)
    }

    @Test func songsThatFailedSayWhyAndWhatToDo() {
        let gone = ImportOutcomeCopy.report(outcome(failed: 2, failure: .unreachable))
        #expect(gone.message
            == "Import failed — the files couldn't be copied. · The iCloud folder, network share or drive they are on didn't answer. Check the connection, then add the same songs again.".dotsKept)
        #expect(gone.isFailure && gone.deadEnd == .notCopied)
        #expect(ImportOutcomeCopy.report(outcome(imported: 9, failed: 1, failure: .missing)).message
            == "Imported 9, 1 failed to copy · They aren't where they were. Connect the drive or share they are on, or find where they moved to, then add them again.".dotsKept)
        let full = ImportOutcomeCopy.report(outcome(failed: 3, failure: .noSpace))
        #expect(full.message
            == "Import failed — the files couldn't be copied. · The space ran out. Free some up, then add the same songs again.".dotsKept)
        #expect(full.deadEnd == .noSpace)
        #expect(ImportOutcomeCopy.report(outcome(imported: 9, failed: 1, failure: .other("“A” is locked."), unplayable: ["wma": 1])).message
            == "Imported 9, 1 failed to copy · “A” is locked. Add the same songs again to try once more. · 1 WMA file wasn't added: Flaccy can't play it.".dotsKept)
        #expect(ImportOutcomeCopy.report(outcome(failed: 1, failure: .noSpace, replaced: 2)).message
            == "1 failed to copy · 2 songs replaced with newer versions · The space ran out. Free some up, then add the same songs again.".dotsKept)
    }

    @Test func theHelpGivesEachPartItsOwnLine() {
        #expect(ImportOutcomeCopy.report(outcome(unplayable: ["wma": 1])).reason
            == "Flaccy can't play WMA files, so this one wasn't added.\nOnce converted to FLAC or MP3, this music plays in Flaccy.")
    }

    @Test func replacedSongsAndAStoppedImportAreJoinedLikeLinux() {
        #expect(ImportOutcomeCopy.report(outcome(imported: 3, replaced: 2)).message
            == "Imported 3 items · 2 songs replaced with newer versions".dotsKept)
        let stopped = ImportOutcomeCopy.report(outcome(imported: 12, stopped: 28))
        #expect(stopped.message == "Imported 12 items · Stopped with 28 songs left. Add the same songs again to finish.".dotsKept)
        #expect(!stopped.isNoOp && !stopped.isDeadEnd)
        let stoppedEarly = ImportOutcomeCopy.report(outcome(stopped: 1))
        #expect(stoppedEarly.message == "Stopped with 1 song left. Add the same songs again to finish.".dotsKept)
        #expect(stoppedEarly.isNoOp && !stoppedEarly.isFailure && !stoppedEarly.isDeadEnd)
    }
}
