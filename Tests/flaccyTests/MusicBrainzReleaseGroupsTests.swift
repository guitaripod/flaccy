import XCTest
@testable import flaccy

/// Picking an album's release group and its genre out of a MusicBrainz search.
/// The Rust twin proves the same answers in `linux/library/src/album_lookup.rs`.
nonisolated final class MusicBrainzReleaseGroupsTests: XCTestCase {

    private func parse(_ text: String, album: String) -> MusicBrainzRelease? {
        let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
        return MusicBrainzReleaseGroups.parse(json, album: album)
    }

    func testTheGenreListIsBundled() {
        XCTAssertGreaterThan(MusicBrainzReleaseGroups.genres.count, 2000)
    }

    func testAReleaseGroupGivesItsFirstYearAndItsMostVotedGenre() {
        let text = #"""
        {"release-groups":[{"id":"g1","title":"The Wall","score":100,"first-release-date":"1979-11-30",
          "releases":[{"id":"r1"},{"id":"r2"}],
          "tags":[{"count":21,"name":"rock"},{"count":23,"name":"progressive rock"},{"count":40,"name":"1979"},
                  {"count":30,"name":"should be public domain"},{"count":23,"name":"art rock"}]}]}
        """#
        XCTAssertEqual(
            parse(text, album: "The Wall"),
            MusicBrainzRelease(id: "r1", releaseGroupID: "g1", year: "1979", genre: "progressive rock")
        )
    }

    func testTagsThatAreNotGenresGiveNoGenre() {
        let text = #"""
        {"release-groups":[{"id":"g1","title":"Sexy People","score":100,"releases":[{"id":"r1"}],
          "tags":[{"count":2,"name":"pitbull"},{"count":1,"name":"title on cover"},{"count":0,"name":"pop"}]}]}
        """#
        let release = parse(text, album: "Sexy People")
        XCTAssertNotNil(release)
        XCTAssertNil(release?.genre)
        XCTAssertNil(release?.year)
    }

    func testTheGroupWhoseTitleAgreesWinsAndADifferentRecordIsNoMatch() {
        let text = #"""
        {"release-groups":[
          {"id":"stray","title":"The Wall","score":100,"first-release-date":"2023","releases":[{"id":"s1"}]},
          {"id":"album","title":"The Wall","score":100,"first-release-date":"1979","releases":[{"id":"a1"},{"id":"a2"}]},
          {"id":"other","title":"The Wall Sessions","score":100,"releases":[{"id":"o1"},{"id":"o2"},{"id":"o3"}]}]}
        """#
        XCTAssertEqual(parse(text, album: "The Wall")?.releaseGroupID, "album")
        XCTAssertNil(parse(text, album: "The Interview"))
        let cases = [
            ("Hybrid Theory (20th anniversary edition)", "Hybrid Theory (20th Anniversary Edition)"),
            ("Sexy People (The Fiat Song)", "Sexy People (Originally Performed by Arianna)"),
            ("Messin’ Around", "Messin' Around"),
            ("Bangarang", "Bangarang EP"),
        ]
        for (group, album) in cases {
            let one = #"{"release-groups":[{"id":"g","title":"\#(group)","score":100,"releases":[{"id":"r"}]}]}"#
            XCTAssertNotNil(parse(one, album: album), album)
        }
    }

    func testASearchAnswerWithoutAUsableGroupGivesNothing() {
        XCTAssertNil(parse(#"{"release-groups":[]}"#, album: "X"))
        XCTAssertNil(parse(#"{"release-groups":[{"id":"g","title":"X"}]}"#, album: "X"))
        let undated = #"{"release-groups":[{"id":"g","title":"X","first-release-date":"????","releases":[{"id":"r"}]}]}"#
        XCTAssertNil(parse(undated, album: "X")?.year)
    }

    func testLuceneOperatorsInATitleAreSearchedAsText() {
        XCTAssertEqual(MusicBrainzReleaseGroups.luceneEscaped("Star Wars: The Old Republic"), #"Star Wars\: The Old Republic"#)
        XCTAssertEqual(MusicBrainzReleaseGroups.luceneEscaped("AC/DC (Live) [1992]"), #"AC\/DC \(Live\) \[1992\]"#)
    }

    func testTheGenreListHoldsGenresAndNotTagNoise() {
        XCTAssertTrue(MusicBrainzReleaseGroups.genres.contains("progressive rock"))
        XCTAssertFalse(MusicBrainzReleaseGroups.genres.contains("pitbull"))
        XCTAssertFalse(MusicBrainzReleaseGroups.genres.contains("title on cover"))
    }
}
