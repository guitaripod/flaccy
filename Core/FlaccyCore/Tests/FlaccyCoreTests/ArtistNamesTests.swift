import XCTest
@testable import FlaccyCore

/// The names the library shows, pinned by the same cases as `linux/library/src/artist_names.rs`.
final class ArtistNamesTests: XCTestCase {

    func testActsKeepTheirWholeName() {
        for name in [
            "Simon & Garfunkel", "Earth, Wind & Fire", "Mumford & Sons", "Florence + The Machine", "Belle & Sebastian",
            "Nick Cave & The Bad Seeds", "Hall & Oates", "Tyler, The Creator", "AC/DC", "JAY-Z & Kanye West",
            "UKF Drum & Bass", "Corvid & Crane", "Melleefresh vs deadmau5", "Melleefresh vs. Deadmau5",
            "Noriko Matsueda & Takahito Eguchi", "Floating Points × Pharoah Sanders", "Jorgensen x BSD",
            "Pearl Jam with Neil Young", "Converge / Agoraphobic Nosebleed", "Sigur Rós", "東京事変", "!!!", "",
        ] {
            XCTAssertEqual(ArtistNames.act(name), name)
        }
    }

    func testGuestsAreLeftOut() {
        let cases = [
            ("Pitbull feat. Ne-Yo", "Pitbull"),
            ("Dyland & Lenny Feat. Pitbull & Beatriz Luengo", "Dyland & Lenny"),
            ("Lil Nas X feat. Cardi B", "Lil Nas X"),
            ("50 Cent Feat. Eminem", "50 Cent"),
            ("Simon & Garfunkel ft. Percy Faith", "Simon & Garfunkel"),
            ("Calvin Harris (feat. Rihanna)", "Calvin Harris"),
            ("Beyoncé featuring JAY-Z", "Beyoncé"),
            ("Sigur Rós FT Björk", "Sigur Rós"),
            ("Drake; PARTYNEXTDOOR", "Drake"),
            ("Mumford & Sons with Baaba Maal feat. The Very Best", "Mumford & Sons with Baaba Maal"),
        ]
        for (credit, act) in cases {
            XCTAssertEqual(ArtistNames.act(credit), act)
        }
    }

    func testCreditsOfOneArtistShareAKey() {
        XCTAssertEqual(ArtistNames.key("Kanye West & Malik Yusef"), ArtistNames.key("Kanye West"))
        XCTAssertEqual(ArtistNames.key("Beyoncé feat. JAY-Z"), ArtistNames.key("BEYONCE"))
        XCTAssertEqual(ArtistNames.key("Lil Nas X feat. Cardi B"), ArtistNames.key("Lil Nas X"))
        XCTAssertNotEqual(ArtistNames.key("Lil Nas X feat. Cardi B"), ArtistNames.key("Lil Nas"))
        XCTAssertNotEqual(ArtistNames.key("!!!"), ArtistNames.key("???"))
        XCTAssertEqual(ArtistNames.key("!!! feat. Meah Pace"), ArtistNames.key("!!!"))
        XCTAssertNotEqual(ArtistNames.key("Crosby, Stills & Nash"), ArtistNames.key("Crosby, Stills, Nash & Young"))
    }

    func testAnAlbumIsShownUnderTheNameOnTheRelease() {
        let bookends = Array(repeating: "Simon & Garfunkel", count: 12)
        XCTAssertEqual(ArtistNames.album(credits: bookends, performers: bookends), "Simon & Garfunkel")

        let throne = Array(repeating: "JAY-Z & Kanye West", count: 3)
        XCTAssertEqual(
            ArtistNames.album(
                credits: throne,
                performers: ["JAY-Z & Kanye West feat. Frank Ocean", "JAY-Z & Kanye West", "JAY-Z & Kanye West ft. Beyoncé"]
            ),
            "JAY-Z & Kanye West"
        )

        let ballads = Array(repeating: "Nick Cave & The Bad Seeds", count: 3)
        XCTAssertEqual(
            ArtistNames.album(
                credits: ballads,
                performers: ["Nick Cave & The Bad Seeds", "Nick Cave & The Bad Seeds & Kylie Minogue", "Nick Cave & The Bad Seeds"]
            ),
            "Nick Cave & The Bad Seeds"
        )
    }

    func testACreditNoSongCarriesWasWrittenOnTheRelease() {
        let credits = Array(repeating: "Berliner Philharmoniker & Herbert von Karajan", count: 2)
        XCTAssertEqual(
            ArtistNames.album(credits: credits, performers: ["Ludwig van Beethoven", "Ludwig van Beethoven"]),
            "Berliner Philharmoniker & Herbert von Karajan"
        )
    }

    func testAnAlbumOfDifferentPartnersIsShownUnderItsLead() {
        let duets = ["Kanye West & Jay-Z", "Kanye West & Rihanna", "Kanye West & Pusha T"]
        XCTAssertEqual(ArtistNames.album(credits: duets, performers: duets), "Kanye West")

        let settled = Array(repeating: "Kanye West & Jay-Z", count: 3)
        XCTAssertEqual(ArtistNames.album(credits: settled, performers: duets), "Kanye West")
    }

    func testACompilationKeepsItsCredit() {
        let credits = Array(repeating: AlbumCredit.variousArtists, count: 4)
        XCTAssertEqual(
            ArtistNames.album(
                credits: credits, performers: ["Gerard K. Marino", "Gerard K. Marino", "Ron Fish", "Cris Velasco & Ron Fish"]
            ),
            AlbumCredit.variousArtists
        )
    }

    func testARosterNamesAnArtistByTheActTheOthersAddTo() {
        let roster = ArtistRoster(credits: [
            "Kanye West", "Kanye West & Malik Yusef", "Kanye West; Fred Hammond",
            "Simon & Garfunkel", "Simon & Garfunkel ft. Percy Faith",
            "Mumford & Sons with Baaba Maal", "Mumford & Sons",
            "Nick Cave & The Bad Seeds", "Nick Cave & Warren Ellis",
            "Florence + The Machine", "Florence + The Machine", "Florence & The Machine",
            "Deadmau5 & Kaskade",
            "Lil Nas X", "Lil Nas X feat. Cardi B",
            "!!!",
        ])
        XCTAssertEqual(roster.name(for: "Kanye West & Malik Yusef"), "Kanye West")
        XCTAssertEqual(roster.name(for: "Simon"), "Simon & Garfunkel")
        XCTAssertEqual(roster.name(for: "Simon & Garfunkel ft. Percy Faith"), "Simon & Garfunkel")
        XCTAssertEqual(roster.name(for: "Mumford & Sons with Baaba Maal"), "Mumford & Sons")
        XCTAssertEqual(roster.name(for: "Nick Cave & Warren Ellis"), "Nick Cave")
        XCTAssertEqual(roster.name(for: "Florence & The Machine"), "Florence + The Machine")
        XCTAssertEqual(roster.name(for: "deadmau5"), "Deadmau5 & Kaskade")
        XCTAssertEqual(roster.name(for: "Lil Nas X feat. Cardi B"), "Lil Nas X")
        XCTAssertEqual(roster.name(for: "!!!"), "!!!")
    }

    func testAShownNameAlwaysLeadsBackToItsArtist() {
        let names = ["Simon", "SIMON", "Björk", "東京事変", "!!!", "Lil Nas", "Earth, Wind", "İbrahim"]
        let joins = [
            " & ", " + ", " x ", " × ", " vs. ", " with ", " / ", "; ", " feat. ", " FT ", " (feat. ", " Featuring ",
        ]
        let credits = names + names.flatMap { first in
            joins.flatMap { join in names.map { first + join + $0 } }
        }
        let roster = ArtistRoster(credits: credits)
        for credit in credits {
            let act = ArtistNames.act(credit)
            XCTAssertEqual(ArtistNames.act(act), act, credit)
            XCTAssertEqual(ArtistNames.key(act), ArtistNames.key(credit), credit)
            XCTAssertEqual(ArtistNames.key(roster.name(for: credit)), ArtistNames.key(credit), credit)
        }
    }

    func testARosterAnswersForAnArtistItDoesNotHold() {
        let roster = ArtistRoster(credits: ["Sigur Rós"])
        XCTAssertEqual(roster.name(for: "Hall & Oates feat. Todd Rundgren"), "Hall & Oates")
        XCTAssertEqual(roster.name(for: "SIGUR ROS"), "Sigur Rós")
        XCTAssertEqual(roster.listedName(for: "sigurros"), "Sigur Rós")
        XCTAssertNil(roster.listedName(for: "Hall & Oates"))
    }

    func testEqualSpellingsSettleTheSameWayEveryTime() {
        for _ in 0..<50 {
            XCTAssertEqual(AlbumCredit.majority(of: ["deadmau5", "Deadmau5"]), "Deadmau5")
            XCTAssertEqual(AlbumCredit.majority(of: ["Beatles", "The Beatles"]), "Beatles")
            XCTAssertEqual(AlbumCredit.majority(of: ["b", "a", "b"]), "b")
            XCTAssertEqual(ArtistRoster(credits: ["JAY-Z", "Jay-Z"]).name(for: "jay z"), "JAY-Z")
        }
    }
}
