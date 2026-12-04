import XCTest
@testable import FlaccyCore

final class SongWorksTests: XCTestCase {

    private func copy(_ title: String, _ album: String, _ number: Int, _ duration: TimeInterval, _ plays: Int, year: String? = nil) -> SongWorks.Copy {
        SongWorks.Copy(
            id: "Artist/\(album)/\(String(format: "%02d", number)) - \(title).flac",
            title: title, artist: "Kanye West", album: album, year: year,
            path: "Artist/\(album)/\(String(format: "%02d", number)) - \(title).flac",
            duration: duration, codec: "FLAC", bitDepth: 24, sampleRate: 48_000, loved: false, playCount: plays
        )
    }

    private func jesusWalks() -> [SongWorks.Copy] {
        [
            copy("Jesus Walks", "The College Dropout", 7, 193.7, 2, year: "2004"),
            copy("Jesus Walks", "Late Orchestration", 12, 193.6, 1, year: "2006"),
            copy("Jesus Walks", "I'm Good", 4, 49.4, 7, year: "2003"),
            copy("Jesus Walks", "Get Well Soon", 4, 35.4, 0, year: "2003"),
            copy("Jesus Walks", "The College Dropout Bonus CD", 2, 298.2, 0, year: "2005"),
        ]
    }

    func testASnippetAndAStudioTakeAreOneWork() {
        XCTAssertEqual(SongWorks.workTitle("Jesus Walks"), "jesuswalks")
        XCTAssertEqual(SongWorks.workTitle("Jesus Walks (snippet)"), "jesuswalks")
        XCTAssertEqual(SongWorks.workTitle("Jesus Walks (Live)"), "jesuswalks")
        XCTAssertEqual(SongWorks.workTitle("Jesus Walks (Remix)"), "jesuswalks")
        XCTAssertEqual(SongWorks.workTitle("Jesus Walks (2011 Remaster)"), "jesuswalks")
        XCTAssertNotEqual(SongWorks.workTitle("Jesus Walks"), SongWorks.workTitle("Jesus Walks (Interlude)"))
    }

    func testAGenericIntroIsNotOneWorkAcrossAlbums() {
        let a = copy("Intro", "I'm Good", 1, 51.0, 3)
        let b = copy("Intro", "The College Dropout", 1, 19.1, 3)
        XCTAssertNotEqual(SongWorks.workKey(title: a.title, artist: a.artist, id: a.id), SongWorks.workKey(title: b.title, artist: b.artist, id: b.id))
    }

    func testTheFullStudioTakeIsTheAutomaticPick() throws {
        let works = SongWorks(copies: jesusWalks(), overrides: [:])
        let work = try XCTUnwrap(works.worksWithCopies.first { $0.title == "Jesus Walks" })
        XCTAssertEqual(work.versions.count, 5)
        XCTAssertEqual(work.automatic, work.preferred)
        XCTAssertEqual(work.preferredVersion.copy.album, "The College Dropout")
        XCTAssertEqual(work.preferredVersion.kind, .studio)
        XCTAssertEqual(work.preferredVersion.copy.duration, 193.7)
        XCTAssertEqual(work.playCount, 10)
        XCTAssertFalse(work.preferredVersion.reasons.contains("short excerpt"))
    }

    func testAPersonCanPickAnotherCopy() throws {
        let copies = jesusWalks()
        let key = SongWorks.workKey(title: copies[2].title, artist: copies[2].artist, id: copies[2].id)
        let works = SongWorks(copies: copies, overrides: [key: copies[2].id])
        let work = try XCTUnwrap(works.work(forID: copies[2].id))
        XCTAssertTrue(work.userChosen)
        XCTAssertEqual(work.preferred, copies[2].id)
        XCTAssertEqual(works.resolve(names: ["04 - Jesus Walks"], owned: copies.map(\.id)), [copies[2].id])
    }

    func testAChoiceWhoseCopyIsGoneFallsBackToTheAutomaticPick() throws {
        let copies = jesusWalks()
        let key = SongWorks.workKey(title: copies[0].title, artist: copies[0].artist, id: copies[0].id)
        let works = SongWorks(copies: copies, overrides: [key: "gone.flac"])
        let work = try XCTUnwrap(works.work(forKey: key))
        XCTAssertFalse(work.userChosen)
        XCTAssertEqual(work.preferred, copies[0].id)
    }

    func testNamesResolveToThePreferredCopyNotTheMostPlayedOne() {
        let copies = jesusWalks()
        let works = SongWorks(copies: copies, overrides: [:])
        XCTAssertEqual(works.resolve(names: ["04 - Jesus Walks"], owned: copies.map(\.id)), [copies[0].id])
    }

    func testANameWhosePreferredCopyIsNotOwnedPlaysAnOwnedCopy() {
        let copies = jesusWalks()
        let works = SongWorks(copies: copies, overrides: [:])
        XCTAssertEqual(works.resolve(names: ["Jesus Walks"], owned: [copies[1].id, copies[3].id]), [copies[1].id])
    }

    func testIntrosResolveByTheirFullTitleNotJustTheWordIntro() {
        let a = copy("Intro", "I'm Good", 1, 51.0, 3, year: "2003")
        let b = copy("Intro feat. John Legend", "Freshmen Adjustment 2", 1, 52.4, 3, year: "2004")
        let works = SongWorks(copies: [a, b], overrides: [:])
        XCTAssertEqual(works.resolve(names: ["01 - Intro feat. John Legend"], owned: [a.id, b.id]), [b.id])
    }

    func testCleanLibraryHidesEveryOtherCopyOfTheWork() {
        let copies = jesusWalks()
        let works = SongWorks(copies: copies, overrides: [:])
        let hidden = works.hiddenIDs(in: copies.map(\.id))
        XCTAssertEqual(hidden.count, 4)
        XCTAssertFalse(hidden.contains(copies[0].id))
        XCTAssertEqual(works.uniquePool(copies.map(\.id)), [copies[0].id])
        XCTAssertEqual(works.uniquePool(copies.map(\.id), preferring: [copies[2].id]), [copies[2].id])
    }

    func testReleaseKindsReadTheAlbumAndItsFolders() {
        XCTAssertEqual(SongWorks.releaseKind(album: "Late Orchestration", path: "Kanye/Live Albums/2006 - Late Orchestration/03.flac"), .live)
        XCTAssertEqual(SongWorks.releaseKind(album: "I'm Good", path: "Kanye/Mixtapes/2003 - I'm Good/01.flac"), .mixtape)
        XCTAssertEqual(SongWorks.releaseKind(album: "VH1 Storytellers", path: "remote://home/42"), .live)
        XCTAssertEqual(SongWorks.releaseKind(album: "The College Dropout Bonus CD", path: ""), .bonus)
        XCTAssertEqual(SongWorks.releaseKind(album: "Stronger - Single", path: ""), .single)
        XCTAssertEqual(SongWorks.releaseKind(album: "Graduation", path: ""), .studio)
    }
}
