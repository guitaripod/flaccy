import XCTest
@testable import FlaccyCore

/// The artist page's shared rules. Each test has a twin of the same name in `linux/shared/src/artist/`, asserting
/// the same values from the same MusicBrainz fixtures.
final class ArtistPageTests: XCTestCase {

    private func fixture(_ name: String) throws -> Data {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/MusicBrainz/\(name).json")
        return try Data(contentsOf: url)
    }

    private func profile(_ name: String) throws -> ArtistProfile {
        try XCTUnwrap(ArtistProfile.decode(fixture(name)))
    }

    private func midYear(_ year: Int) -> Int64 {
        let date = Calendar.current.date(from: DateComponents(year: year, month: 6, day: 15, hour: 12))!
        return Int64(date.timeIntervalSince1970)
    }

    private func play(_ at: Int64, _ title: String, _ duration: Int64) -> ArtistPlay {
        ArtistPlay(timestamp: at, titleKey: title.lowercased(), title: title, duration: duration)
    }

    // MARK: - A: listening

    func testA1SongsFoldSpellingsAndSplitMeasuredFromUnmeasuredPlays() {
        let plays = [
            ArtistPlay(timestamp: midYear(2019), titleKey: "one", title: "One", duration: 400),
            ArtistPlay(timestamp: midYear(2019) + 60, titleKey: "one", title: "One - Remastered", duration: 0),
            ArtistPlay(timestamp: midYear(2020), titleKey: "one", title: "One", duration: 0),
            ArtistPlay(timestamp: midYear(2020) + 60, titleKey: "fade to black", title: "Fade to Black", duration: 420),
        ]
        let listening = ArtistListening.tally(plays, throughYear: 2020)
        XCTAssertEqual(listening.plays, 4)
        XCTAssertEqual(listening.songs.count, 2)
        XCTAssertEqual(listening.songs[0].title, "One")
        XCTAssertEqual(listening.songs[0].plays, 3)
        XCTAssertEqual(listening.songs[0].measuredSeconds, 400)
        XCTAssertEqual(listening.songs[0].unmeasuredPlays, 2)
        XCTAssertEqual(listening.songs[1].title, "Fade to Black")
    }

    func testA2TheTimelineKeepsQuietYearsAndRunsThroughTheGivenYear() {
        let plays = [play(midYear(2016), "A", 200), play(midYear(2016) + 1, "A", 200), play(midYear(2018), "B", 200)]
        let listening = ArtistListening.tally(plays, throughYear: 2020)
        XCTAssertEqual(listening.years.map(\.year), [2016, 2017, 2018, 2019, 2020])
        XCTAssertEqual(listening.years.map(\.plays), [2, 0, 1, 0, 0])
        XCTAssertEqual(listening.peakYear, ArtistYearPlays(year: 2016, plays: 2))
        XCTAssertEqual(listening.first?.title, "A")
        XCTAssertEqual(listening.lastTimestamp, midYear(2018))
    }

    func testA3UndatedPlaysCountButStayOffTheTimelineAndFirstPlay() {
        let listening = ArtistListening.tally([play(0, "Old", 200), play(midYear(2021), "New", 200)], throughYear: 2021)
        XCTAssertEqual(listening.plays, 2)
        XCTAssertEqual(listening.years, [ArtistYearPlays(year: 2021, plays: 1)])
        XCTAssertEqual(listening.first, ArtistFirstPlay(timestamp: midYear(2021), title: "New"))
    }

    func testA4APeakTieGoesToTheLaterYear() {
        let listening = ArtistListening.tally([play(midYear(2010), "A", 1), play(midYear(2012), "A", 1)], throughYear: 2012)
        XCTAssertEqual(listening.peakYear, ArtistYearPlays(year: 2012, plays: 1))
    }

    func testA5NoPlaysIsAnEmptyHistory() {
        let listening = ArtistListening.tally([], throughYear: 2024)
        XCTAssertEqual(listening, ArtistListening())
        XCTAssertNil(listening.peakYear)
        XCTAssertNil(listening.standing)
    }

    func testA6ListeningTimeMeasuresUnmeasuredPlaysWithTheLibraryCopy() {
        var listening = ArtistListening.tally([
            play(midYear(2020), "Known", 0), play(midYear(2020), "Known", 0), play(midYear(2020), "Stranger", 0),
            play(midYear(2020), "Timed", 300),
        ], throughYear: 2020)
        listening.rank = 4
        let facts = listening.facts(owned: [("known", 250), ("timed", 300), ("never", 100)])
        XCTAssertEqual(facts, ArtistListeningFacts(plays: 4, seconds: 250 * 2 + 210 + 300, rank: 4, heard: 2, owned: 3))
    }

    func testA7UnheardSongsAreTheOwnedOnesWithoutAPlayEachOnce() {
        let listening = ArtistListening.tally([play(midYear(2020), "Heard", 100)], throughYear: 2020)
        XCTAssertEqual(listening.unheard(ownedTitleKeys: ["heard", "fresh", "other", "fresh"]), [1, 2])
    }

    func testA8TheStandingNamesTheRankOnlyNearTheTop() {
        var listening = ArtistListening.tally([play(midYear(2020), "A", 100)], throughYear: 2020)
        listening.rank = 1
        XCTAssertEqual(listening.standing, .mostPlayed(plays: 1))
        listening.rank = 100
        XCTAssertEqual(listening.standing, .ranked(rank: 100, plays: 1))
        listening.rank = 101
        XCTAssertEqual(listening.standing, .played(plays: 1))
    }

    // MARK: - B: discography

    func testB1KindsFollowTheStoreRules() {
        func minutes(_ lengths: [Double]) -> [Double] { lengths.map { $0 * 60 } }
        XCTAssertEqual(ReleaseKind.of(title: "One", trackSeconds: minutes([4])), .single)
        XCTAssertEqual(ReleaseKind.of(title: "One", trackSeconds: minutes([4, 4, 4])), .single)
        XCTAssertEqual(ReleaseKind.of(title: "Long", trackSeconds: minutes([12])), .ep)
        XCTAssertEqual(ReleaseKind.of(title: "Six", trackSeconds: minutes([4, 4, 4, 4, 4, 4])), .ep)
        XCTAssertEqual(ReleaseKind.of(title: "Seven", trackSeconds: minutes([3, 3, 3, 3, 3, 3, 3])), .album)
        XCTAssertEqual(ReleaseKind.of(title: "Two long", trackSeconds: minutes([16, 16])), .album)
        XCTAssertEqual(ReleaseKind.of(title: "Unknown", trackSeconds: []), .album)
    }

    func testB2TitlesTellLiveRecordsAndBestOfs() {
        let full = Array(repeating: 240.0, count: 12)
        XCTAssertEqual(ReleaseKind.of(title: "S&M (Live)", trackSeconds: full), .live)
        XCTAssertEqual(ReleaseKind.of(title: "MTV Unplugged in New York", trackSeconds: full), .live)
        XCTAssertEqual(ReleaseKind.of(title: "Greatest Hits", trackSeconds: full), .compilation)
        XCTAssertEqual(ReleaseKind.of(title: "The Very Best of Kiss", trackSeconds: full), .compilation)
        XCTAssertEqual(ReleaseKind.of(title: "Delivery", trackSeconds: full), .album)
    }

    func testB3YearsReadFromTheFrontOfTheTag() {
        XCTAssertEqual(ArtistDiscography.year(of: "1991"), 1991)
        XCTAssertEqual(ArtistDiscography.year(of: " 1991-08-12"), 1991)
        XCTAssertNil(ArtistDiscography.year(of: "91"))
        XCTAssertNil(ArtistDiscography.year(of: "Unknown"))
        XCTAssertNil(ArtistDiscography.year(of: nil))
    }

    func testB4NewestFirstWithUndatedRecordsLastByTitle() {
        let releases = [
            ArtistRelease(title: "b side", yearTag: nil, latestAdded: 0, plays: 0),
            ArtistRelease(title: "Old", yearTag: "1990", latestAdded: 0, plays: 0),
            ArtistRelease(title: "New", yearTag: "2001-02-03", latestAdded: 0, plays: 0),
            ArtistRelease(title: "A side", yearTag: nil, latestAdded: 0, plays: 0),
        ]
        XCTAssertEqual(ArtistDiscography.newestFirst(releases), [2, 1, 3, 0])
    }

    func testB5FeaturedIsTheNewestThenAnotherMostPlayed() {
        let releases = [
            ArtistRelease(title: "Debut", yearTag: "1990", latestAdded: 5, plays: 40),
            ArtistRelease(title: "Latest", yearTag: "2020", latestAdded: 1, plays: 90),
            ArtistRelease(title: "Same year", yearTag: "2020", latestAdded: 9, plays: 0),
            ArtistRelease(title: "Undated", yearTag: nil, latestAdded: 99, plays: 40),
        ]
        let featured = ArtistDiscography.featured(releases)
        XCTAssertEqual(featured.latest, 2)
        XCTAssertEqual(featured.favourite, 1)
        let ties = [
            ArtistRelease(title: "A", yearTag: "2000", latestAdded: 1, plays: 3),
            ArtistRelease(title: "B", yearTag: "2000", latestAdded: 1, plays: 3),
            ArtistRelease(title: "C", yearTag: "1999", latestAdded: 1, plays: 3),
        ]
        let tied = ArtistDiscography.featured(ties)
        XCTAssertEqual(tied.latest, 1)
        XCTAssertEqual(tied.favourite, 0)
        XCTAssertNil(ArtistDiscography.featured([ArtistRelease(title: "Only", yearTag: "2000", latestAdded: 0, plays: 9)]).favourite)
    }

    func testB6ChipsAndTheCountTheHeroStates() {
        XCTAssertEqual(ReleaseShelf.chips(for: [.album, .album]), [])
        XCTAssertEqual(ReleaseShelf.chips(for: [.album, .single, .ep, .compilation]), [.all, .albums, .singlesAndEPs, .compilations])
        XCTAssertEqual(ArtistDiscography.count(credited: [], appearsOn: 0), ArtistReleaseCount.none)
        XCTAssertEqual(ArtistDiscography.count(credited: [], appearsOn: 3), .appearsOn(3))
        XCTAssertEqual(ArtistDiscography.count(credited: [.album, .album], appearsOn: 1), .albums(2))
        XCTAssertEqual(ArtistDiscography.count(credited: [.album, .ep], appearsOn: 0), .releases(2))
    }

    // MARK: - C: profile

    func testC1AGroupThatEndedHasItsFormerMembersInTheOrderTheyJoined() throws {
        let nirvana = try profile("artist-nirvana")
        XCTAssertEqual(nirvana.mbid, "5b11f4ce-a62d-471e-81fc-a69a8278c7da")
        XCTAssertEqual(nirvana.kind, .group)
        XCTAssertEqual(nirvana.begin, PartialDate(year: 1987))
        XCTAssertEqual(nirvana.end, PartialDate(year: 1994, month: 4, day: 5))
        XCTAssertTrue(nirvana.ended)
        XCTAssertEqual(nirvana.origin, "Aberdeen, United States")
        XCTAssertEqual(nirvana.currentMemberCount, 0)
        XCTAssertEqual(nirvana.genres, ["grunge", "alternative rock", "rock", "noise rock", "acoustic rock", "sludge metal"])
        XCTAssertEqual(nirvana.members.map(\.name).prefix(4), ["Aaron Burckhard", "Krist Novoselic", "Kurt Cobain", "Dale Crover"])
        XCTAssertEqual(nirvana.members.count, 9)
        let kurt = try XCTUnwrap(nirvana.members.first { $0.name == "Kurt Cobain" })
        XCTAssertEqual(kurt.roles, ["vocals", "guitar"])
        XCTAssertTrue(kurt.founder)
        XCTAssertEqual(kurt.status, .former)
        XCTAssertEqual(kurt.spans.count, 1)
        XCTAssertEqual(kurt.firstYear, 1987)
        XCTAssertEqual(kurt.lastYear, 1994)
        let krist = try XCTUnwrap(nirvana.members.first { $0.name == "Krist Novoselic" })
        XCTAssertEqual(krist.roles, ["vocals", "bass", "accordion"])
        let dale = try XCTUnwrap(nirvana.members.first { $0.name == "Dale Crover" })
        XCTAssertEqual(dale.spans.map { $0.begin?.year }, [1987, 1990])
        XCTAssertEqual(dale.lastYear, 1990)
        XCTAssertEqual(nirvana.life(today: PartialDate(year: 2026, month: 12, day: 11)),
                       .group(formed: PartialDate(year: 1987), disbanded: PartialDate(year: 1994, month: 4, day: 5), hasDisbanded: true,
                              origin: "Aberdeen, United States"))
        XCTAssertEqual(nirvana.activeYears?.start, 1987)
        XCTAssertEqual(nirvana.activeYears?.end, 1994)
    }

    func testC2AGroupStillGoingPutsCurrentMembersFirst() throws {
        let metallica = try profile("artist-metallica")
        XCTAssertEqual(metallica.currentMemberCount, 4)
        XCTAssertEqual(metallica.members.map(\.name), [
            "James Hetfield", "Lars Ulrich", "Kirk Hammett", "Robert Trujillo",
            "Dave Mustaine", "Ron McGovney", "Cliff Burton", "Jason Newsted",
        ])
        XCTAssertEqual(metallica.members.map(\.status), [.current, .current, .current, .current, .former, .former, .former, .former])
        XCTAssertEqual(metallica.members[1].roles, ["drums", "percussion"])
        XCTAssertNil(metallica.members[0].lastYear)
        XCTAssertEqual(metallica.origin, "Los Angeles, United States")
        XCTAssertEqual(metallica.genres, ["thrash metal", "heavy metal", "metal", "hard rock", "rock"])
        XCTAssertEqual(metallica.wikidata, "Q15920")
        XCTAssertEqual(metallica.links.map(\.kind), [.official, .soundcloud, .youtube, .instagram, .x, .tiktok, .facebook, .bluesky, .discogs])
        XCTAssertEqual(metallica.links.first?.url, "https://www.metallica.com/")
        XCTAssertNil(metallica.activeYears?.end)
    }

    func testC7ABandStillGoingCountsMembersListedWithoutDates() throws {
        let beachHouse = try profile("artist-beach-house")
        XCTAssertFalse(beachHouse.ended)
        XCTAssertEqual(beachHouse.members.map(\.name), ["Alex Scally", "Victoria Legrand"])
        XCTAssertEqual(beachHouse.members.map(\.status), [.unknown, .unknown])
        XCTAssertEqual(beachHouse.currentMemberCount, 2)
        XCTAssertEqual(beachHouse.links.map(\.kind), [.official, .bandcamp, .youtube, .instagram, .x, .facebook])
        XCTAssertEqual(beachHouse.wikidata, "Q812842")
        XCTAssertEqual(beachHouse.beginArea, "Baltimore")
    }

    func testC3APersonHasABirthdayAnAgeAndTheBandsTheyPlayIn() throws {
        let grohl = try profile("artist-dave-grohl")
        XCTAssertEqual(grohl.kind, .person)
        XCTAssertTrue(grohl.members.isEmpty)
        XCTAssertEqual(grohl.life(today: PartialDate(year: 2026, month: 1, day: 13)),
                       .person(born: PartialDate(year: 1969, month: 1, day: 14), died: nil, hasDied: false, birthplace: "Warren", age: 56))
        XCTAssertEqual(grohl.life(today: PartialDate(year: 2026, month: 1, day: 14)),
                       .person(born: PartialDate(year: 1969, month: 1, day: 14), died: nil, hasDied: false, birthplace: "Warren", age: 57))
        let bands = grohl.memberOf
        XCTAssertEqual(bands.filter { $0.status == .current }.map(\.name), ["Foo Fighters", "Them Crooked Vultures"])
        XCTAssertEqual(bands.filter { $0.status == .former }.map(\.name), ["Dain Bramage", "Scream", "Nirvana", "Queens of the Stone Age"])
        XCTAssertEqual(bands.first { $0.name == "Queens of the Stone Age" }?.spans.count, 2)
        XCTAssertEqual(bands.first { $0.name == "Queens of the Stone Age" }?.lastYear, 2013)
        XCTAssertEqual(bands.first { $0.name == "Foo Fighters" }?.roles, ["vocals", "guitar"])
        XCTAssertEqual(bands.first { $0.name == "Nirvana" }?.roles, ["vocals", "drums"])
        XCTAssertEqual(bands.filter { $0.status == .unknown }.first?.name, "Chevy Metal")
        XCTAssertNil(grohl.activeYears)
    }

    func testC4AComposerAndADuoThatEnded() throws {
        let zimmer = try profile("artist-hans-zimmer")
        XCTAssertEqual(zimmer.kind, .person)
        XCTAssertEqual(zimmer.disambiguation, "German score composer")
        XCTAssertEqual(zimmer.origin, "Frankfurt am Main, United States")
        if case let .person(_, _, _, birthplace, age) = zimmer.life(today: PartialDate(year: 2026, month: 12, day: 11)) {
            XCTAssertEqual(birthplace, "Frankfurt am Main")
            XCTAssertEqual(age, 69)
        } else {
            XCTFail("a person")
        }
        let daftPunk = try profile("artist-daft-punk")
        XCTAssertEqual(daftPunk.members.map(\.name), ["Guy‐Manuel de Homem‐Christo", "Thomas Bangalter"])
        XCTAssertEqual(daftPunk.members.map(\.status), [.former, .former])
        XCTAssertEqual(daftPunk.members[0].roles, ["guitar", "drums", "synthesizer"])
        XCTAssertEqual(daftPunk.members[1].roles, ["bass", "keyboards", "synthesizer"])
        XCTAssertEqual(daftPunk.links.first, ArtistLink(kind: .official, url: "https://daftpunk.com/"))
    }

    func testC5DatesKeepWhatIsKnownAndAgesNeedWholeDays() {
        XCTAssertEqual(PartialDate("1988-05"), PartialDate(year: 1988, month: 5))
        XCTAssertNil(PartialDate(""))
        XCTAssertNil(PartialDate("abc"))
        XCTAssertNil(PartialDate(year: 1969).years(until: PartialDate(year: 2026, month: 1, day: 1)))
        XCTAssertEqual(PartialDate(year: 1946, month: 1, day: 8).years(until: PartialDate(year: 2016, month: 1, day: 10)), 70)
        XCTAssertEqual(ArtistRoles.canonical(["original", "Lead Vocals", "accordion", "guitar", "accordion", "membranophone"]),
                       ["vocals", "guitar", "accordion"])
    }

    func testC6LinksKeepTheFirstOfEachKindAndSkipEndedOnes() throws {
        let json = """
        {"id":"x","name":"X","type":"Group","relations":[
          {"type":"official homepage","target-type":"url","ended":true,"url":{"resource":"https://old.example"}},
          {"type":"official homepage","target-type":"url","url":{"resource":"https://new.example"}},
          {"type":"social network","target-type":"url","url":{"resource":"https://x.com/band"}},
          {"type":"social network","target-type":"url","url":{"resource":"https://twitter.com/band"}},
          {"type":"social network","target-type":"url","url":{"resource":"https://m.facebook.com/band"}},
          {"type":"social network","target-type":"url","url":{"resource":"https://notfacebook.com/band"}},
          {"type":"youtube","target-type":"url","url":{"resource":"ftp://nope"}}
        ]}
        """
        let profile = try XCTUnwrap(ArtistProfile.decode(Data(json.utf8)))
        XCTAssertEqual(profile.kind, .group)
        XCTAssertEqual(profile.links, [
            ArtistLink(kind: .official, url: "https://new.example"),
            ArtistLink(kind: .x, url: "https://x.com/band"),
            ArtistLink(kind: .facebook, url: "https://m.facebook.com/band"),
        ])
        XCTAssertNil(ArtistProfile.decode(Data("{}".utf8)))
    }

    // MARK: - D: lookup

    func testD1ARecordNamesTheArtistANameSearchNeedsAnExactName() throws {
        XCTAssertEqual(ArtistProfileLookup.mbid(fromReleaseGroups: try fixture("search-release-group-nevermind"), artist: "nirvana"),
                       "5b11f4ce-a62d-471e-81fc-a69a8278c7da")
        XCTAssertNil(ArtistProfileLookup.mbid(fromReleaseGroups: try fixture("search-release-group-nevermind"), artist: "Foo Fighters"))
        XCTAssertEqual(ArtistProfileLookup.mbid(fromArtistSearch: try fixture("search-artist-nirvana"), artist: "Nirvana"),
                       "5b11f4ce-a62d-471e-81fc-a69a8278c7da")
        XCTAssertNil(ArtistProfileLookup.mbid(fromArtistSearch: try fixture("search-artist-nirvana"), artist: "Approaching"))
        XCTAssertNil(ArtistProfileLookup.mbid(fromArtistSearch: Data("{\"error\":\"busy\"}".utf8), artist: "Nirvana"))
    }

    func testD1bAnArtistIsFoundByANameTheyAreAlsoKnownBy() {
        let groups = Data("""
        {"release-groups":[{"score":100,"artist-credit":[{"name":"宇多田ヒカル","artist":
            {"id":"utada","name":"宇多田ヒカル","aliases":[{"name":"Hikaru Utada"},{"name":"Utada"}]}}]}]}
        """.utf8)
        XCTAssertEqual(ArtistProfileLookup.mbid(fromReleaseGroups: groups, artist: "Hikaru Utada"), "utada")
        XCTAssertNil(ArtistProfileLookup.mbid(fromReleaseGroups: groups, artist: "Ringo Sheena"))
        let search = Data("""
        {"artists":[{"id":"son","name":"[Hikaru Utada’s son]","score":100},
            {"id":"utada","name":"宇多田ヒカル","score":74,"aliases":[{"name":"Hikaru Utada"}]},
            {"id":"tribute","name":"Hikaru Utada","score":40}]}
        """.utf8)
        XCTAssertEqual(ArtistProfileLookup.mbid(fromArtistSearch: search, artist: "Hikaru Utada"), "utada")
        XCTAssertNil(ArtistProfileLookup.mbid(fromArtistSearch: search, artist: "Hikaru"))
    }

    func testD2WikipediaInThePersonsLanguageThenEnglish() throws {
        let sitelinks = try fixture("wikidata-nirvana-sitelinks")
        XCTAssertEqual(ArtistProfileLookup.wikipediaArticle(fromSitelinks: sitelinks, item: "Q11649", languages: ["fi", "en"])?.title, "Nirvana (yhtye)")
        XCTAssertEqual(ArtistProfileLookup.wikipediaArticle(fromSitelinks: sitelinks, item: "Q11649", languages: ["xx", "en"])?.language, "en")
        XCTAssertEqual(ArtistProfileLookup.wikipediaArticle(fromSitelinks: sitelinks, item: "Q11649", languages: ["xx", "en"])?.title, "Nirvana (band)")
        XCTAssertNil(ArtistProfileLookup.wikipediaArticle(fromSitelinks: sitelinks, item: "Q1", languages: ["en"]))
        let intro = try XCTUnwrap(ArtistProfileLookup.wikipediaIntro(try fixture("wikipedia-fi-nirvana-intro")))
        XCTAssertTrue(intro.hasPrefix("Nirvana oli vuosina 1987–1994 toiminut yhdysvaltalainen rock-yhtye."))
        XCTAssertEqual(ArtistProfileLookup.cleanedIntro("Björk ( ; born 1965) is a singer ().\n\n\nShe sings."),
                       "Björk (born 1965) is a singer.\n\nShe sings.")
        XCTAssertEqual(ArtistProfileLookup.cleanedIntro("is a British  musician, \u{00A0} composer"), "is a British musician, composer")
    }

    func testD4MemberPortraitsComeFromWikidataByMusicBrainzId() throws {
        let data = try fixture("wikidata-portraits")
        let portraits = ArtistProfileLookup.portraits(fromSparql: data)
        XCTAssertEqual(portraits.count, 9)
        XCTAssertEqual(portraits["ac05e29f-0561-4445-bb26-5562d2389531"],
                       "https://commons.wikimedia.org/wiki/Special:FilePath/Krist%20Novoselic%2015A.jpg?width=400")
        XCTAssertEqual(portraits["2bc0d70f-d569-4158-ace7-001566b16d9f"],
                       "https://commons.wikimedia.org/wiki/Special:FilePath/Alex%20Scally%20Coachella%202010.jpg?width=400")
        XCTAssertNil(portraits["a4ccb5a7-2ab7-4e9a-a4a4-d82d7bbd4c3b"])
        XCTAssertEqual(
            ArtistProfileLookup.portraitQuery(mbids: ["2BC0D70F-D569-4158-ACE7-001566B16D9F", "\" } DROP", "a06e38d2-2510-4729-b731-56e83fb9dfcc", "2bc0d70f-d569-4158-ace7-001566b16d9f"]),
            "SELECT ?mbid ?image WHERE { VALUES ?mbid { \"2bc0d70f-d569-4158-ace7-001566b16d9f\" \"a06e38d2-2510-4729-b731-56e83fb9dfcc\" } ?item wdt:P434 ?mbid . ?item wdt:P18 ?image . }"
        )
        XCTAssertNil(ArtistProfileLookup.portraitQuery(mbids: ["Nirvana"]))
        XCTAssertNil(ArtistProfileLookup.portraits(fromSparql: Data("{}".utf8))["x"])
    }

    func testD3QueriesEscapeSearchSyntaxAndAnswersAgeByOutcome() {
        XCTAssertEqual(ArtistProfileLookup.releaseGroupQuery(artist: "AC/DC", album: "Back in Black (Live)"),
                       "releasegroup:(back in black \\(live\\)) AND artist:(ac\\/dc)")
        XCTAssertEqual(ArtistProfileLookup.releaseGroupQuery(artist: "x", album: "a/\u{301}b"),
                       "releasegroup:(a\\/\u{301}b) AND artist:(x)")
        XCTAssertEqual(ArtistProfileLookup.artistQuery("The \"Band\""), "\"The \\\"Band\\\"\"")
        let start = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(ArtistProfileLookup.isFresh(.found, fetchedAt: start, now: start.addingTimeInterval(29 * 86_400)))
        XCTAssertFalse(ArtistProfileLookup.isFresh(.found, fetchedAt: start, now: start.addingTimeInterval(31 * 86_400)))
        XCTAssertFalse(ArtistProfileLookup.isFresh(.missing, fetchedAt: start, now: start.addingTimeInterval(8 * 86_400)))
        XCTAssertFalse(ArtistProfileLookup.isFresh(.failed, fetchedAt: start, now: start.addingTimeInterval(3_601)))
        XCTAssertFalse(ArtistProfileLookup.isFresh(.found, fetchedAt: start, now: start.addingTimeInterval(-1)))
        let stands = ArtistProfileLookup.foundUntilAnHour(from: start)
        XCTAssertTrue(ArtistProfileLookup.isFresh(.found, fetchedAt: stands, now: start.addingTimeInterval(3_599)))
        XCTAssertFalse(ArtistProfileLookup.isFresh(.found, fetchedAt: stands, now: start.addingTimeInterval(3_600)))
    }
}
