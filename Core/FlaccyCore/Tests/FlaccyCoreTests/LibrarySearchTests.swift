import XCTest
@testable import FlaccyCore

final class LibrarySearchTests: XCTestCase {

    private let matches: [(String, [String], Bool)] = [
        ("", ["anything"], true),
        ("   ", ["anything"], true),
        ("ROAD", ["Abbey Road", "The Beatles"], true),
        ("beatles abbey", ["Abbey Road", "The Beatles"], true),
        ("abbey beatles road", ["Abbey Road", "The Beatles"], true),
        ("beatles revolver", ["Abbey Road", "The Beatles"], false),
        ("sigur ros", ["Sigur Rós"], true),
        ("SIGUR RÓS", ["Sigur Ros"], true),
        ("acdc", ["AC/DC"], true),
        ("ac dc", ["AC/DC"], true),
        ("ac/dc", ["AC/DC"], true),
        ("ac-dc", ["ACDC"], true),
        ("ac/dc", ["AC DC"], true),
        ("jay-z", ["Jay Z"], true),
        ("dont stop", ["Don't Stop Me Now"], true),
        ("don't", ["Dont Stop Me Now"], true),
        ("rem", ["R.E.M."], true),
        ("r.e.m.", ["REM"], true),
        ("÷", ["÷"], true),
        ("÷", ["÷ (Deluxe)"], true),
        ("÷", ["Divide"], false),
        ("!!!", ["!!!"], true),
        ("roadthe", ["Abbey Road", "The Beatles"], false),
        ("jayz", ["Jay-Z"], true),
        ("東京", ["東京事変"], true),
        ("simon and garfunkel", ["Simon & Garfunkel"], true),
        ("simon & garfunkel", ["Simon & Garfunkel"], true),
        ("simon & garfunkel", ["Simon and Garfunkel"], true),
        ("simon and", ["Simon & Garfunkel"], true),
        ("simon and garfunkel", ["Paul Simon"], false),
        ("guns and roses", ["Guns N' Roses"], true),
        ("guns & roses", ["Guns N' Roses"], true),
        ("guns n roses", ["Guns & Roses"], true),
        ("florence and the machine", ["Florence + the Machine"], true),
        ("earth wind and fire", ["Earth, Wind & Fire"], true),
        ("tom and jerry", ["Tom&Jerry"], true),
        ("ich und ich", ["Ich & Ich"], true),
        ("chino y nacho", ["Chino & Nacho"], true),
        ("bigflo et oli", ["Bigflo & Oli"], true),
        ("samir och viktor", ["Samir & Viktor"], true),
        ("and", ["Simon & Garfunkel"], false),
        ("you and i", ["You & Me"], false),
        ("rock and roll", ["Rock Steady", "Rolling Stones"], false),
        ("ed sheeran ÷", ["Divide", "Ed Sheeran"], true),
        ("+", ["Florence + the Machine"], true),
        ("+", ["Simon & Garfunkel"], false),
        ("asap rocky", ["A$AP Rocky"], true),
        ("a$ap", ["ASAP Rocky"], true),
        ("suicideboys", ["$uicideboy$"], true),
        ("pink", ["P!nk"], true),
        ("p!nk", ["Pink"], true),
        ("helpi", ["Help!"], false),
        ("spy x family", ["SPY×FAMILY"], true),
        ("son tung", ["Sơn Tùng M-TP"], true),
        ("ام كلثوم", ["أم كلثوم"], true),
        ("perfume", ["Ｐｅｒｆｕｍｅ"], true),
        ("สว", ["สวัสดี"], true),
        ("ส", ["สิ่งของ"], true),
    ]

    func testS1HaystacksMatchTheSharedVectors() {
        let cases: [([String], String)] = [
            (["Abbey Road", "The Beatles"], "abbey road\nthe beatles"),
            (["AC/DC"], "ac dc\nacdc"),
            (["Sigur Rós", "Ágætis byrjun"], "sigur ros\nagaetis byrjun"),
            (["Don't Stop Me Now"], "don t stop me now\ndont stop me now"),
            (["R.E.M."], "r e m\nrem"),
            (["÷"], "÷"),
            (["  !!!  "], "!!!"),
            (["Motörhead", "Björk", "Mötley Crüe"], "motorhead\nbjork\nmotley crue"),
            (["Straße", "ŁÓDŹ", "İstanbul"], "strasse\nlodz\nistanbul"),
            (["Beyonce\u{0301}"], "beyonce"),
            (["東京事変  スポーツ"], "東京事変 スポーツ"),
            (["Jay-Z", ""], "jay z\njayz\n"),
            (["Simon & Garfunkel"], "simon garfunkel\nsimon & garfunkel"),
            (["Florence + the Machine"], "florence the machine\nflorence + the machine"),
            (["Tom&Jerry"], "tom jerry\ntomjerry\ntom & jerry"),
            (["Guns N' Roses"], "guns n roses"),
            (["÷ (Deluxe)"], "deluxe\n÷ deluxe"),
            (["A$AP Rocky"], "a ap rocky\naap rocky\nasap rocky"),
            (["$uicideboy$"], "uicideboy\nsuicideboys"),
            (["P!nk", "Help!"], "p nk\npnk\npink\nhelp"),
            (["Hunter × Hunter"], "hunter hunter\nhunter x hunter\nhunter × hunter"),
            (["Sơn Tùng M-TP"], "son tung m tp\nson tung mtp"),
            (["Ștefan Bănică"], "stefan banica"),
            (["Артём Ёлкин"], "артем елкин"),
            (["Νότης Σφακιανάκης"], "νοτησ σφακιανακησ"),
            (["أُمّ كُلْثُوم"], "ام كلثوم"),
            (["Ｐｅｒｆｕｍｅ＆Ｃｏ"], "perfume co\nperfumeco\nperfume & co"),
            (["E=MC²"], "e mc2\nemc2"),
        ]
        for (fields, expected) in cases {
            XCTAssertEqual(
                Array(LibrarySearch.haystack(fields).unicodeScalars),
                Array(expected.unicodeScalars),
                "\(fields)"
            )
        }
    }

    func testS2MatchesAgreeWithTheSharedVectors() {
        for (text, fields, expected) in matches {
            let query = LibrarySearch.Query(text)
            XCTAssertEqual(query.matches(fields: fields), expected, "\(text) in \(fields)")
            if !query.isEmpty {
                XCTAssertEqual(
                    query.matches(haystack: LibrarySearch.haystack(fields)), expected, "\(text) in the haystack of \(fields)"
                )
            }
        }
    }

    func testS3RanksAgreeWithTheSharedVectors() {
        let cases: [(String, String, [String], LibrarySearch.Rank?)] = [
            ("abbey road", "Abbey Road", [], .exact),
            ("acdc", "AC/DC", [], .exact),
            ("ac dc", "AC/DC", [], .exact),
            ("ac/dc", "AC DC", [], .exact),
            ("abbey", "Abbey Road", [], .prefix),
            ("abbey ro", "Abbey Road", [], .prefix),
            ("road", "Abbey Road", [], .wordPrefix),
            ("ro ab", "Abbey Road", [], .wordPrefix),
            ("bey", "Abbey Road", [], .contains),
            ("road bey", "Abbey Road", [], .contains),
            ("beatles", "Abbey Road", ["The Beatles"], .elsewhere),
            ("beatles abbey", "Abbey Road", ["The Beatles"], .prefix),
            ("abbey road", "Come Together", ["The Beatles", "Abbey Road"], .elsewhere),
            ("abbey road", "Abbey Road", ["The Beatles", "Abbey Road"], .exact),
            ("abbey road", "Abbey Road Medley", ["Abbey"], .prefix),
            ("metallica one", "One", ["Metallica", "...And Justice for All"], .exact),
            ("metallica one", "One [Live cover on Metallica]", ["KoRn", "Live & Rare"], .wordPrefix),
            ("metallica one", "Spit Out the Bone", ["Metallica", "Hardwired"], .contains),
            ("metallica two", "One", ["Metallica", "...And Justice for All"], nil),
            ("stones", "Abbey Road", ["The Beatles"], nil),
            ("", "Abbey Road", [], nil),
            ("bjork", "Björk", [], .exact),
            ("simon and garfunkel", "Simon & Garfunkel", [], .exact),
            ("simon & garfunkel", "Simon & Garfunkel", [], .exact),
            ("simon & garfunkel", "Simon and Garfunkel", [], .exact),
            ("simon garfunkel", "Simon & Garfunkel", [], .exact),
            ("simon garfunkel", "Simon and Garfunkel", [], .exact),
            ("simon and", "Simon & Garfunkel", [], .prefix),
            ("simon and gar", "Simon & Garfunkel", [], .prefix),
            ("garfunkel and simon", "Simon & Garfunkel", [], .wordPrefix),
            ("simon and garfunkel bookends", "Bookends", ["Simon & Garfunkel"], .exact),
            ("simon and garfunkel hearts and bones", "Hearts and Bones", ["Simon & Garfunkel"], .exact),
            ("metallica and", "Love & Hate", ["Metallica"], .wordPrefix),
            ("and justice for all", "...And Justice for All", ["Metallica"], .exact),
            ("guns and roses", "Guns N' Roses", [], .exact),
            ("you and me", "You and Me", ["Alice & Bob"], .exact),
            ("a$ap rocky", "ASAP Rocky", [], .exact),
            ("asap", "A$AP Rocky", [], .prefix),
            ("÷", "÷", [], .exact),
            ("÷", "÷ (Deluxe)", [], .prefix),
            ("ed sheeran ÷", "÷", ["Ed Sheeran"], .exact),
            ("ed sheeran ÷", "÷ (Deluxe)", ["Ed Sheeran"], .prefix),
            ("ed sheeran ÷", "+", ["Ed Sheeran"], .elsewhere),
            ("ed sheeran ÷", "Ed Sheeran", [], .exact),
        ]
        for (text, name, other, expected) in cases {
            XCTAssertEqual(LibrarySearch.Query(text).rank(name: name, other: other), expected, "\(text) for \(name)")
        }
    }

    func testS4RanksOrderBestFirst() {
        let ranks: [LibrarySearch.Rank] = [.elsewhere, .contains, .exact, .wordPrefix, .prefix]
        XCTAssertEqual(ranks.sorted(), [.exact, .prefix, .wordPrefix, .contains, .elsewhere])
    }

    func testS7TheBestAnswersComeFirstAndTheRestKeepTheirOrder() {
        let titles = ["Someone", "One More Time", "Stone", "One", "Zero"]
        let query = LibrarySearch.Query("one")
        XCTAssertEqual(LibrarySearch.bestFirst(titles) { query.rank(name: $0) }, ["One", "One More Time", "Someone", "Stone"])
    }

    /// Every row a query matches has a rank and every row it does not has none,
    /// so no list can hold a row the ranked results leave out.
    func testS5ARowHasARankExactlyWhenItMatches() {
        for (text, _, _) in matches {
            let query = LibrarySearch.Query(text)
            for (_, fields, _) in matches {
                let isRanked = query.rank(name: fields[0], other: Array(fields.dropFirst())) != nil
                XCTAssertEqual(isRanked, !query.isEmpty && query.matches(fields: fields), "\(text) for \(fields)")
            }
        }
    }

    /// Every accented letter Unicode knows in Latin, Greek and Cyrillic is read
    /// as the letter under its accents, but for the few in scripts of phonetics.
    func testS6EveryAccentedLetterIsReadAsItsLetter() {
        let ranges: [ClosedRange<UInt32>] = [0xC0...0x24F, 0x370...0x52F, 0x1E00...0x1FFF]
        for letter in ranges.joined().compactMap(Unicode.Scalar.init) where letter.properties.isLowercase {
            let parts = String(letter).decomposedStringWithCanonicalMapping.unicodeScalars
            guard let base = parts.first, parts.count > 1, !"ſʒϒ".unicodeScalars.contains(base) else { continue }
            XCTAssertEqual(LibrarySearch.haystack([String(letter)]), LibrarySearch.haystack([String(base)]), "U+\(String(letter.value, radix: 16))")
        }
    }
}
