import FlaccyCore
import XCTest
@testable import flaccy

/// Picking an album's release group and its genre out of a MusicBrainz search.
/// The Rust twin proves the same answers in `linux/library/src/album_lookup.rs`.
nonisolated final class MusicBrainzReleaseGroupsTests: XCTestCase {

    private func release(_ text: String, _ artist: String, _ album: String) -> MusicBrainzRelease? {
        let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
        return CatalogMatch.Wanted(title: album, artist: artist).flatMap { MusicBrainzReleaseGroups.parse(json, wanted: $0) }
    }

    /// One release group as MusicBrainz writes it, credited to `artist`.
    private func group(_ id: String, _ title: String, _ artist: String, _ rest: String) -> String {
        #"{"id":"\#(id)","title":"\#(title)","artist-credit":[{"name":"\#(artist)","artist":{"name":"\#(artist)"}}],\#(rest)}"#
    }

    private func groups(_ groups: String...) -> String {
        #"{"release-groups":[\#(groups.joined(separator: ","))]}"#
    }

    func testTheGenreListIsBundled() {
        XCTAssertGreaterThan(MusicBrainzReleaseGroups.genres.count, 2000)
    }

    func testAReleaseGroupGivesItsFirstYearAndItsMostVotedGenre() {
        let text = groups(group("g1", "The Wall", "Pink Floyd", #"""
        "score":100,"first-release-date":"1979-11-30","releases":[{"id":"r1"},{"id":"r2"}],
        "tags":[{"count":21,"name":"rock"},{"count":23,"name":"progressive rock"},{"count":40,"name":"1979"},
                {"count":30,"name":"should be public domain"},{"count":23,"name":"art rock"}]
        """#))
        XCTAssertEqual(
            release(text, "Pink Floyd", "The Wall"),
            MusicBrainzRelease(
                id: "r1", releaseGroupID: "g1", year: "1979", genre: "progressive rock",
                artistNames: ["Pink Floyd", "Pink Floyd", "Pink Floyd"]
            )
        )
    }

    func testTagsThatAreNotGenresGiveNoGenre() {
        let text = groups(group("g1", "Sexy People", "Arianna", #"""
        "score":100,"releases":[{"id":"r1"}],
        "tags":[{"count":2,"name":"pitbull"},{"count":1,"name":"title on cover"},{"count":0,"name":"pop"}]
        """#))
        let release = release(text, "Arianna", "Sexy People")
        XCTAssertNotNil(release)
        XCTAssertNil(release?.genre)
        XCTAssertNil(release?.year)
    }

    func testTheGroupThatAgreesWinsAndADifferentRecordIsNoMatch() {
        let text = groups(
            group("stray", "The Wall", "Pink Floyd", #""score":100,"first-release-date":"2023","releases":[{"id":"s1"}]"#),
            group("album", "The Wall", "Pink Floyd", #""score":100,"first-release-date":"1979","releases":[{"id":"a1"},{"id":"a2"}]"#),
            group("other", "The Wall Sessions", "Pink Floyd", #""score":100,"releases":[{"id":"o1"},{"id":"o2"},{"id":"o3"}]"#),
            group("theirs", "The Wall", "Night Owls", #""score":100,"releases":[{"id":"t1"},{"id":"t2"},{"id":"t3"},{"id":"t4"}]"#)
        )
        XCTAssertEqual(release(text, "Pink Floyd", "The Wall")?.releaseGroupID, "album")
        XCTAssertEqual(release(text, "Night Owls", "The Wall")?.releaseGroupID, "theirs")
        XCTAssertNil(release(text, "Local Band", "The Wall"))
        XCTAssertNil(release(text, "Pink Floyd", "The Interview"))
        let cases = [
            ("Hybrid Theory (20th anniversary edition)", "Hybrid Theory (20th Anniversary Edition)"),
            ("Sexy People (The Fiat Song)", "Sexy People"),
            ("Messin’ Around", "Messin' Around"),
            ("Bangarang", "Bangarang EP"),
        ]
        for (title, album) in cases {
            let one = groups(group("g", title, "Pitbull", #""score":100,"releases":[{"id":"r"}]"#))
            XCTAssertNotNil(release(one, "Pitbull", album), album)
        }
        let green = groups(group("g", "Weezer (Green Album)", "Weezer", #""score":100,"releases":[{"id":"r"}]"#))
        XCTAssertNil(release(green, "Weezer", "Weezer (Blue Album)"))
    }

    func testAReleaseIsFoundUnderEveryNameOfItsArtistAndHandsThemOn() {
        let text = #"""
        {"release-groups":[{"id":"g","title":"First Love","score":100,"releases":[{"id":"r"}],
          "artist-credit":[{"name":"宇多田ヒカル","joinphrase":"","artist":{"name":"宇多田ヒカル","sort-name":"Utada, Hikaru",
          "aliases":[{"name":"Utada"},{"name":"宇多田光"}]}}]}]}
        """#
        for artist in ["宇多田ヒカル", "Hikaru Utada", "utada", "宇多田光"] {
            let names = release(text, artist, "First Love")?.artistNames ?? []
            XCTAssertTrue(names.contains("Hikaru Utada") && names.contains("宇多田光"), "\(artist): \(names)")
        }
        XCTAssertNil(release(text, "Mika Nakashima", "First Love"))
        let joint = #"""
        {"release-groups":[{"id":"g","title":"Watch the Throne","score":100,"releases":[{"id":"r"}],
          "artist-credit":[{"name":"JAY‐Z","joinphrase":" & ","artist":{"name":"JAY‐Z"}},{"name":"Kanye West","artist":{"name":"Ye"}}]}]}
        """#
        XCTAssertEqual(release(joint, "Jay-Z & Kanye West", "Watch the Throne")?.artistNames.first, "JAY‐Z & Kanye West")
        XCTAssertNotNil(release(joint, "Kanye West", "Watch the Throne"))
    }

    func testASearchAnswerWithoutAUsableGroupGivesNothing() {
        XCTAssertNil(release(#"{"release-groups":[]}"#, "Y", "X"))
        XCTAssertNil(release(#"{"error":"busy"}"#, "Y", "X"))
        XCTAssertNil(release(groups(group("g", "X", "Y", #""score":100"#)), "Y", "X"))
        XCTAssertNil(release(#"{"release-groups":[{"id":"g","title":"X","releases":[{"id":"r"}]}]}"#, "Y", "X"))
        let undated = release(groups(group("g", "X", "Y", #""first-release-date":"????","releases":[{"id":"r"}]"#)), "Y", "X")
        XCTAssertNotNil(undated)
        XCTAssertNil(undated?.year)
    }

    func testTheGenreListHoldsGenresAndNotTagNoise() {
        XCTAssertTrue(MusicBrainzReleaseGroups.genres.contains("progressive rock"))
        XCTAssertFalse(MusicBrainzReleaseGroups.genres.contains("pitbull"))
        XCTAssertFalse(MusicBrainzReleaseGroups.genres.contains("title on cover"))
    }
}
