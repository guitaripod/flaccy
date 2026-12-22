import XCTest
@testable import FlaccyCore

/// The same cases as `catalog_match.rs` in `linux/library`.
final class CatalogMatchTests: XCTestCase {

    private typealias Record = (title: String, artist: String)

    /// What was asked for, what came back, and how well they agree.
    private static let albums: [(asked: Record, answered: Record, agreement: CatalogMatch.Agreement?)] = [
        (("Lungs", "Florence + The Machine"), ("Lungs", "Florence + The Machine"), .init(title: .written, artist: .same)),
        (("Lungs", "Florence and the Machine"), ("LUNGS", "Florence + the Machine"), .init(title: .written, artist: .same)),
        (("Bookends", "Simon and Garfunkel"), ("Bookends", "Simon & Garfunkel"), .init(title: .written, artist: .same)),
        (("Appetite for Destruction", "Guns N' Roses"), ("Appetite For Destruction (Super Deluxe Edition)", "Guns N’ Roses"), .init(title: .clean, artist: .same)),
        (("The Black Album", "Jay Z"), ("The Black Album", "JAŸ-Z"), .init(title: .written, artist: .same)),
        (("Straight Outta Compton", "N.W.A."), ("Straight Outta Compton", "N.W.A"), .init(title: .written, artist: .same)),
        (("M!ssundaztood", "Pink"), ("M!ssundaztood (Expanded Edition)", "P!nk"), .init(title: .clean, artist: .same)),
        (("Long.Live.ASAP", "ASAP Rocky"), ("LONG.LIVE.A$AP", "A$AP Rocky"), .init(title: .written, artist: .same)),
        (("Ágætis byrjun", "Sigur Ros"), ("Agaetis Byrjun", "Sigur Rós"), .init(title: .written, artist: .same)),
        (("Soul Mining", "The The"), ("Soul Mining", "The The"), .init(title: .written, artist: .same)),
        (("Abbey Road (Remastered)", "Beatles, The"), ("Abbey Road (Remastered 2009)", "The Beatles"), .init(title: .clean, artist: .same)),
        (("Abbey Road", "The Beatles"), ("Abbey Road (2019 Mix)", "The Beatles"), .init(title: .bare, artist: .same)),
        (("1989", "Taylor Swift"), ("1989 (Deluxe)", "Taylor Swift"), .init(title: .clean, artist: .same)),
        (("1989", "Taylor Swift"), ("1989 (Taylor's Version)", "Taylor Swift"), .init(title: .bare, artist: .same)),
        (("Rumours Deluxe Edition", "Fleetwood Mac"), ("Rumours", "Fleetwood Mac"), .init(title: .clean, artist: .same)),
        (("Ready to Die", "The Notorious B.I.G."), ("Ready To Die the Remaster", "The Notorious B.I.G."), .init(title: .clean, artist: .same)),
        (("Exodus", "Bob Marley & The Wailers"), ("Exodus 30th Anniversary Edition", "Bob Marley & The Wailers"), .init(title: .clean, artist: .same)),
        (("Bangarang EP", "Skrillex"), ("Bangarang", "Skrillex"), .init(title: .clean, artist: .same)),
        (("Dance No More - Single", "Harry Styles"), ("Dance No More", "Harry Styles"), .init(title: .clean, artist: .same)),
        (("Burial - EP", "Burial"), ("Burial", "Burial"), .init(title: .clean, artist: .same)),
        (("Queen - Deluxe Edition", "Queen"), ("Queen (2011 Remaster)", "Queen"), .init(title: .clean, artist: .same)),
        (("Bangarang (EP)", "Skrillex"), ("Bangarang", "Skrillex"), .init(title: .clean, artist: .same)),
        (("Interstellar OST", "Hans Zimmer"), ("Interstellar (Original Motion Picture Soundtrack)", "Hans Zimmer"), .init(title: .clean, artist: .same)),
        (("Hot Fuss, Volume 2", "The Killers"), ("Hot Fuss, Vol. 2", "The Killers"), .init(title: .written, artist: .same)),
        (("Pink Floyd - The Wall (1979)", "Pink Floyd"), ("The Wall", "Pink Floyd"), .init(title: .clean, artist: .same)),
        (("The Band - Music from Big Pink", "The Band"), ("Music From Big Pink", "The Band"), .init(title: .clean, artist: .same)),
        (("The Score", "Fugees"), ("Fugees - The Score", "Fugees"), .init(title: .clean, artist: .same)),
        (("Gold", "ABBA"), ("ABBA Gold", "ABBA"), .init(title: .loose, artist: .same)),
        (("Legend", "Bob Marley & The Wailers"), ("Legend: The Best of Bob Marley and the Wailers (Deluxe Edition)", "Bob Marley & The Wailers"), .init(title: .loose, artist: .same)),
        (("÷", "Ed Sheeran"), ("÷ (Deluxe)", "Ed Sheeran"), .init(title: .clean, artist: .same)),
        (("×", "Ed Sheeran"), ("x (Deluxe Edition)", "Ed Sheeran"), .init(title: .clean, artist: .same)),
        (("( )", "Sigur Rós"), ("()", "Sigur Rós"), .init(title: .written, artist: .same)),
        (("Louden Up Now", "!!!"), ("Louden Up Now", "!!!"), .init(title: .written, artist: .same)),
        (("Private Eyes", "Hall & Oates"), ("Private Eyes (Expanded Edition)", "Daryl Hall & John Oates"), .init(title: .clean, artist: .related)),
        (("Doggystyle", "Snoop Doggy Dogg"), ("Doggystyle", "Snoop Dogg"), .init(title: .written, artist: .related)),
        (("Purple Rain", "Prince and The Revolution"), ("Purple Rain", "Prince"), .init(title: .written, artist: .related)),
        (("Watch the Throne", "Kanye West & Jay-Z"), ("Watch The Throne (Deluxe)", "JAY Z"), .init(title: .clean, artist: .related)),
        (("Band on the Run", "Paul McCartney & Wings"), ("Band On The Run", "Wings"), .init(title: .written, artist: .related)),
        (("Moon Safari", "Air (French Band)"), ("Moon Safari", "Air"), .init(title: .written, artist: .related)),
        (("Beethoven: Symphonies Nos. 5 & 6", "Herbert von Karajan"), ("Beethoven: Symphonies Nos. 5 & 6", "Berliner Philharmoniker, Herbert von Karajan"), .init(title: .written, artist: .related)),
        (("Timber", "Pitbull feat. Ke$ha"), ("Timber (feat. Kesha)", "Pitbull"), .init(title: .clean, artist: .same)),
        (("First Love", "宇多田ヒカル"), ("First Love (Remastered 2014)", "Hikaru Utada"), nil),
        (("LOVE", "中島美嘉"), ("LOVE", "Mika Nakashima"), nil),
        (("Группа крови", "Кино"), ("Группа крови", "Kino"), nil),
        (("Fantasy", "周杰倫 (Jay Chou)"), ("Fantasy", "Jay Chou"), .init(title: .written, artist: .same)),
        (("Map of the Soul : 7", "BTS (방탄소년단)"), ("MAP OF THE SOUL : 7", "방탄소년단"), .init(title: .written, artist: .same)),
        (("范特西 Fantasy", "周杰倫"), ("范特西", "周杰伦"), nil),
        (("范特西", "周杰倫"), ("范特西", "周杰伦"), nil),
        (("范特西 Fantasy", "Jay Chou"), ("Fantasy", "Jay Chou"), .init(title: .loose, artist: .same)),
        (("화양연화 pt.1", "BTS"), ("The Most Beautiful Moment in Life, Pt. 1", "BTS"), nil),
        (("화양연화", "BTS"), ("The Most Beautiful Moment in Life", "BTS"), nil),
        (("范特西", "周杰倫"), ("Score", "2CELLOS"), nil),
        (("Pulp Fiction", "Various Artists"), ("Pulp Fiction (Music From The Motion Picture)", "Various Artists"), .init(title: .clean, artist: .same)),
        (("Pulp Fiction", "V.A."), ("Pulp Fiction: Music From the Motion Picture", "Various"), .init(title: .clean, artist: .same)),
        (("Greatest Hits", "Various Artists"), ("Greatest Hits (80s)", "Various Artists"), nil),
        (("Score", "Various Artists"), ("Score", "2CELLOS"), nil),
        (("Pulp Fiction", "Dick Dale"), ("Pulp Fiction", "Various Artists"), nil),
        (("Greatest Hits", "The Band"), ("Greatest Hits II", "Queen"), nil),
        (("Greatest Hits", "Local Band"), ("Greatest Hits", "The Band"), nil),
        (("Greatest Hits", "Queen"), ("Greatest Hits II", "Queen"), nil),
        (("Led Zeppelin IV", "Led Zeppelin"), ("Led Zeppelin II (Deluxe Edition)", "Led Zeppelin"), nil),
        (("Led Zeppelin", "Led Zeppelin"), ("Led Zeppelin II", "Led Zeppelin"), nil),
        (("÷", "Ed Sheeran"), ("x (Deluxe Edition)", "Ed Sheeran"), nil),
        (("+", "Ed Sheeran"), ("=", "Ed Sheeran"), nil),
        (("Thriller", "Uncle Bob and the Tractors"), ("Thriller", "Eddie & the Hot Rods"), nil),
        (("Hello", "Sisters of the Lake"), ("Hello", "Eyes of Autumn"), nil),
        (("The Album", "Velvet Teacups"), ("Russian Roulette - The 3rd Mini Album", "Red Velvet"), nil),
        (("Soul Mining", "The The"), ("Mining the Soul", "Rita MacNeil"), nil),
        (("The Interview", "Night Owls"), ("The Interview Sessions", "Night Owls"), nil),
        (("The Black Album", "Jay Z"), ("Collision Course", "JAY Z"), nil),
        (("Lungs", "Florence + The Machine"), ("Between Two Lungs", "Florence + The Machine"), nil),
        (("Map of the Soul : 7", "BTS"), ("MAP OF THE SOUL : PERSONA", "BTS"), nil),
        (("Demo", "Sunday Choir"), ("Demo", "Sunday Service Choir"), .init(title: .written, artist: .related)),
        (("Hybrid Theory (20th Anniversary Edition)", "Linkin Park"), ("Hybrid Theory (20th anniversary edition)", "Linkin Park"), .init(title: .written, artist: .same)),
        (("Album Title (Deluxe Edi", "Night Owls"), ("Album Title", "Night Owls"), .init(title: .clean, artist: .same)),
        (("Album Title (Live at the Fi", "Night Owls"), ("Album Title", "Night Owls"), .init(title: .bare, artist: .same)),
        (("1989 (Deluxe)", "Taylor Swift"), ("1989 (Taylor's Version)", "Taylor Swift"), .init(title: .bare, artist: .same)),
        (("Weezer (Blue Album)", "Weezer"), ("Weezer", "Weezer"), .init(title: .bare, artist: .same)),
        (("Weezer (Blue Album)", "Weezer"), ("Weezer (Green Album)", "Weezer"), nil),
        (("Closer (Live)", "Night Owls"), ("Closer (Acoustic)", "Night Owls"), nil),
        (("Greatest Hits (Vol. 1)", "Queen"), ("Greatest Hits (Vol. 2)", "Queen"), nil),
        (("Greatest Hits (Vol. 2)", "Queen"), ("Greatest Hits", "Queen"), nil),
        (("Greatest Hits", "Queen"), ("Greatest Hits: Vol. 2", "Queen"), nil),
        (("Greatest Hits (Vol. 2 Deluxe Edition)", "Queen"), ("Greatest Hits", "Queen"), nil),
        (("Greatest Hits (Vol. 2)", "Queen"), ("Greatest Hits, Volume II", "Queen"), .init(title: .written, artist: .same)),
        (("Greatest Hits (Vol. 2) [FLAC]", "Queen"), ("Greatest Hits, Vol. 2", "Queen"), .init(title: .bare, artist: .same)),
        (("Greatest Hits: Volume Two - Remastered", "Queen"), ("Greatest Hits, Vol.2", "Queen"), .init(title: .clean, artist: .same)),
        (("Another Brick in the Wall (Part 2)", "Pink Floyd"), ("Another Brick In The Wall, Pt. 2", "Pink Floyd"), .init(title: .written, artist: .same)),
        (("Another Brick in the Wall (Part 2)", "Pink Floyd"), ("Another Brick In The Wall, Pt. 1", "Pink Floyd"), nil),
        (("화양연화 pt.1", "BTS"), ("화양연화 pt.2", "BTS"), nil),
        (("화양연화 pt.1", "BTS"), ("화양연화", "BTS"), nil),
        (("The Score (Disc 2)", "Fugees"), ("The Score", "Fugees"), .init(title: .written, artist: .same)),
        (("The Score CD1", "Fugees"), ("The Score (Expanded Edition)", "Fugees"), .init(title: .clean, artist: .same)),
        (("Pulp Fiction (CD 1)", "Various Artists"), ("Pulp Fiction (Music From The Motion Picture)", "Various Artists"), .init(title: .clean, artist: .same)),
        (("Queen - Disc 1", "Queen"), ("Queen", "Queen"), .init(title: .written, artist: .same)),
    ]

    /// The same, with the other names its artist goes by.
    private static let known: [(asked: Record, names: [String], answered: Record, agreement: CatalogMatch.Agreement?)] = [
        (("First Love", "宇多田ヒカル"), ["Hikaru Utada", "宇多田光"], ("First Love (Remastered 2014)", "Hikaru Utada"), .init(title: .clean, artist: .same)),
        (("Группа крови", "Kino"), ["Кино", "Kino"], ("Группа крови", "Кино"), .init(title: .written, artist: .same)),
        (("范特西", "周杰伦"), ["周杰倫", "Jay Chou"], ("范特西", "周杰倫"), .init(title: .written, artist: .same)),
        (("Traveler", "Official髭男dism"), ["OFFICIAL HIGE DANDISM"], ("Traveler", "OFFICIAL HIGE DANDISM"), .init(title: .written, artist: .same)),
        (("Kifak Inta", "Fairuz"), ["فيروز", "Fairouz"], ("Kifak Inta", "Fairouz"), .init(title: .written, artist: .same)),
        (("Home", "Dixie Chicks"), ["The Chicks", "Dixie Chicks"], ("Home", "The Chicks"), .init(title: .written, artist: .same)),
        (("Dixie Chicks - Home", "The Chicks"), ["Dixie Chicks"], ("Home", "The Chicks"), .init(title: .clean, artist: .same)),
        (("Greatest Hits", "วงข้างบ้าน"), [], ("Greatest Hits", "The Cure"), nil),
        (("Fantasy", "周杰倫"), ["Jay Chou"], ("Score", "2CELLOS"), nil),
        (("Live", "Кино"), ["Kino"], ("Live", "AC/DC"), nil),
    ]

    private static let unknown: [Record] = [
        ("Unknown Album", "Queen"),
        ("Greatest Hits", "Unknown Artist"),
        ("Greatest Hits", "[unknown]"),
        ("", "Queen"),
        ("Greatest Hits", "  "),
    ]

    private static let artists: [(name: String, other: String, areOne: Bool)] = [
        ("Simon and Garfunkel", "Simon & Garfunkel", true),
        ("Beatles", "The Beatles", true),
        ("Beatles, The", "The Beatles", true),
        ("Beyonce", "Beyoncé", true),
        ("Kesha", "Ke$ha", true),
        ("AC/DC", "ACDC", true),
        ("!!!", "!!!", true),
        ("Pitbull feat. Ne-Yo", "Pitbull", true),
        ("鄧麗君", "鄧麗君 (Teresa Teng)", true),
        ("BTS (방탄소년단)", "BTS", true),
        ("Local Band", "The Local Band", true),
        ("The The", "The Theme", false),
        ("The Four Neighbours", "4 Non Blondes", false),
        ("Sunday Choir", "Sunday Service Choir", false),
        ("Simon & Garfunkel", "Simon", false),
        ("Kanye West & Jay-Z", "Jay-Z", false),
        ("Nirvana (UK)", "Nirvana", false),
        ("أم كلثوم", "Fairuz", false),
        ("Various Artists", "George Gershwin", false),
        ("宇多田ヒカル", "Hikaru Utada", false),
        ("Snoop Doggy Dogg", "Snoop Dogg", false),
        ("Garage Kids", "Garage King", false),
    ]

    func testAnAnswerCountsOnlyWhenItsTitleAndArtistAgree() throws {
        for (asked, answered, agreement) in Self.albums {
            let wanted = try XCTUnwrap(CatalogMatch.Wanted(title: asked.title, artist: asked.artist))
            XCTAssertEqual(wanted.agreement(title: answered.title, credits: [answered.artist]), agreement, "\(asked) against \(answered)")
        }
    }

    func testAgreeingWorksBothWays() throws {
        for (asked, answered, agreement) in Self.albums {
            let wanted = try XCTUnwrap(CatalogMatch.Wanted(title: answered.title, artist: answered.artist))
            XCTAssertEqual(wanted.agreement(title: asked.title, credits: [asked.artist]), agreement, "\(answered) against \(asked)")
        }
    }

    func testAnArtistIsFoundUnderEveryNameTheyGoByAndUnderNoOther() throws {
        for (asked, names, answered, agreement) in Self.known {
            let wanted = try XCTUnwrap(CatalogMatch.Wanted(title: asked.title, artist: asked.artist)).known(as: names)
            XCTAssertEqual(wanted.agreement(title: answered.title, credits: [answered.artist]), agreement, "\(asked) against \(answered)")
        }
        let fourSeasons = try XCTUnwrap(CatalogMatch.Wanted(title: "Four Seasons", artist: "Orchestra of the Third Floor"))
        XCTAssertNil(fourSeasons.agreement(title: "Four Seasons", credits: ["Vivaldi; The Bach Orchestra", "Vivaldi", "Вивальди"]))
        XCTAssertEqual(fourSeasons.known(as: []).agreement(title: "Four Seasons", credits: ["Orchestra of the Third Floor"])?.artist, .same)
    }

    func testARecordIsSearchedAsTaggedAndThenPlainly() throws {
        func searches(_ title: String, _ artist: String) throws -> [String] {
            try XCTUnwrap(CatalogMatch.Wanted(title: title, artist: artist)).searches
        }
        XCTAssertEqual(try searches("Pink Floyd - The Wall (1979) [FLAC]", "Pink Floyd"), ["Pink Floyd The Wall (1979) [FLAC]", "Pink Floyd The Wall"])
        XCTAssertEqual(try searches("Timber - Single", "Pitbull feat. Ke$ha"), ["Pitbull Timber - Single", "Pitbull Timber"])
        XCTAssertEqual(try searches("Abbey Road (2019 Mix)", "The Beatles"), ["The Beatles Abbey Road (2019 Mix)", "The Beatles Abbey Road"])
        XCTAssertEqual(try searches("(What's the Story) Morning Glory?", "Oasis"), ["Oasis (What's the Story) Morning Glory?", "Oasis Morning Glory?"])
        XCTAssertEqual(try searches("The Wall", "Pink Floyd"), ["Pink Floyd The Wall"])
        XCTAssertEqual(try searches("( )", "Sigur Rós"), ["Sigur Rós ( )"])
        XCTAssertEqual(try searches("Pulp Fiction", "V.A."), ["Pulp Fiction"])
        func plain(_ title: String) throws -> String {
            try XCTUnwrap(CatalogMatch.Wanted(title: title, artist: "Nirvana")).plainTitle
        }
        XCTAssertEqual(try plain("Silver For Monsters..."), "Silver For Monsters")
        XCTAssertEqual(try plain("Lithium (Remastered 2021)"), "Lithium")
        XCTAssertEqual(try plain("Hello (feat. X)"), "Hello")
        XCTAssertEqual(try plain("Bleach (Volume II) [FLAC]"), "Bleach vol 2")
        XCTAssertEqual(try searches("Bleach (Disc 2)", "Nirvana"), ["Nirvana Bleach"])
        XCTAssertEqual(try plain("..."), "...")
    }

    func testOnlyATitleThatAgreesMakesTheArtistsOtherNamesWorthAskingFor() throws {
        let wanted = try XCTUnwrap(CatalogMatch.Wanted(title: "First Love", artist: "宇多田ヒカル"))
        XCTAssertTrue(wanted.isTitled(asOneOf: ["Deep River", "First Love (Remastered 2014)"]))
        XCTAssertFalse(wanted.isTitled(asOneOf: ["Deep River", "Hello"]))
        XCTAssertFalse(wanted.isKnownByOtherNames)
        XCTAssertTrue(wanted.known(as: ["Hikaru Utada"]).isKnownByOtherNames)
        let compilation = try XCTUnwrap(CatalogMatch.Wanted(title: "Greatest Hits", artist: "Various Artists"))
        XCTAssertFalse(compilation.isTitled(asOneOf: ["Greatest Hits"]))
    }

    func testNothingIsAskedAboutARecordWithoutAName() {
        for (title, artist) in Self.unknown {
            XCTAssertNil(CatalogMatch.Wanted(title: title, artist: artist), "\(title) by \(artist)")
        }
        XCTAssertNotNil(CatalogMatch.Wanted(title: "Unknown Pleasures", artist: "Joy Division"))
    }

    func testANameThatStandsInForAnotherIsNobody() {
        for name in ["", " ", "Unknown", "unknown artist", "[unknown]", "<Unknown Artist>", "Various Artists", "various", "V.A."] {
            XCTAssertFalse(CatalogMatch.isSomebody(name), name)
        }
        for name in ["The Unknowns", "Unknown Mortal Orchestra", "!!!", "周杰伦", "Various Cruelties"] {
            XCTAssertTrue(CatalogMatch.isSomebody(name), name)
        }
    }

    func testOneArtistIsNeverTakenForAnother() {
        for (name, other, areOne) in Self.artists {
            XCTAssertEqual(CatalogMatch.isSameArtist(name, other), areOne, "\(name) and \(other)")
            XCTAssertEqual(CatalogMatch.isSameArtist(other, name), areOne, "\(other) and \(name)")
        }
    }

    func testTheBestAnswerIsTakenWhereverItStandsAndTheFirstOfEquals() throws {
        let found: [(title: String, artist: String, id: Int)] = [
            ("1989 (Taylor's Version)", "Taylor Swift", 1),
            ("1989 (Deluxe)", "Taylor Swift", 2),
            ("1989", "Ryan Adams", 3),
            ("1989 (Deluxe Edition)", "Taylor Swift", 4),
        ]
        let wanted = try XCTUnwrap(CatalogMatch.Wanted(title: "1989", artist: "Taylor Swift"))
        XCTAssertEqual(wanted.best(found) { ($0.title, $0.artist) }?.id, 2)
        XCTAssertNil(wanted.best([found[2]]) { ($0.title, $0.artist) })
        XCTAssertNil(wanted.best(found) { _ in nil })
    }

    func testANameOfAnyShapeAgreesWithItself() {
        let pieces = [
            "(", ")", "[", "", " - ", ": ", "é", "×", "÷", "The ", ", The", "範", "ß", "İ", "&", " and ", "\u{301}", "👩‍🎤", "1989", " x ",
        ]
        for first in pieces {
            for second in pieces {
                for third in pieces {
                    let name = first + second + third
                    guard let wanted = CatalogMatch.Wanted(title: name, artist: name) else { continue }
                    XCTAssertTrue(CatalogMatch.isSameArtist(name, name), name)
                    XCTAssertEqual(wanted.agreement(title: name, credits: [name])?.title, .written, name)
                }
            }
        }
    }
}
