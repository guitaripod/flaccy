import FlaccyCore
import XCTest
@testable import flaccy

/// What a catalogue answers is used only when it is what was asked about, and a source in trouble is never one that has
/// nothing. The Rust twin proves the same answers in `linux/library/src/album_lookup.rs`.
nonisolated final class MetadataSourcesTests: XCTestCase {

    /// Every service on this device's own address, each request answered by what `answer` says about its unescaped path.
    private func sources(
        _ answer: @escaping @Sendable (String) -> LoopbackServer.Answer
    ) async throws -> (sources: MetadataSources, server: LoopbackServer) {
        let server = try LoopbackServer { answer($0.string?.removingPercentEncoding ?? "") }
        await server.start()
        addTeardownBlock { server.stop() }
        let home = "http://127.0.0.1:\(server.port)"
        let sources = MetadataSources(
            musicBrainz: .init(home, .open), coverArtArchive: .init(home, .open), deezer: .init(home, .open),
            pictures: .init("", .open)
        )
        return (sources, server)
    }

    /// Deezer's answer to a search, whose covers lead back to a service with the paths `/cover/<title>`.
    private static func albums(_ albums: (title: String, artist: String)...) -> LoopbackServer.Answer {
        listing(albums.map { album in
            #"{"title":"\#(album.title)","artist":{"name":"\#(album.artist)"},"cover_xl":"https://127.0.0.1:9/\#(album.artist)"}"#
        })
    }

    private static func artist(_ name: String, _ picture: String) -> String {
        #"{"name":"\#(name)","picture_big":"https://cdn/small.jpg","picture_xl":"https://cdn/images/artist/\#(picture)/1000x1000.jpg"}"#
    }

    private static func listing(_ rows: [String]) -> LoopbackServer.Answer {
        .init(body: #"{"data":[\#(rows.joined(separator: ","))]}"#)
    }

    /// MusicBrainz's answer to an artist search: one artist by every name they have.
    private static func named(_ name: String, _ aliases: String...) -> LoopbackServer.Answer {
        .init(body: #"{"artists":[{"name":"\#(name)","aliases":[\#(aliases.map { #"{"name":"\#($0)"}"# }.joined(separator: ","))]}]}"#)
    }

    /// Whether Deezer has the album. Its cover is at an address nobody answers, so one that is asked for throws.
    private func hasCover(_ sources: MetadataSources, _ artist: String, _ album: String, names: [String] = []) async -> Bool {
        do {
            return try await sources.deezerCover(artist: artist, album: album, names: names) != nil
        } catch {
            return error == .transport
        }
    }

    private func failure<Value>(_ answer: () async throws -> Value?) async -> EnrichmentFailure? {
        do {
            _ = try await answer()
            return nil
        } catch {
            return error as? EnrichmentFailure
        }
    }

    func testACoverIsOnlyEverTheAlbumsOwn() async throws {
        let (sources, server) = try await sources { path in
            path.hasPrefix("/search/album")
                ? Self.albums(("Greatest Hits II", "Queen"), ("Greatest Hits", "Queen")) : Self.named("Somebody Else")
        }
        let theirs = await hasCover(sources, "Queen", "Greatest Hits")
        let somebodyElses = await hasCover(sources, "The Band", "Greatest Hits")
        let nobodys = await hasCover(sources, "Unknown Artist", "Greatest Hits")
        XCTAssertTrue(theirs)
        XCTAssertFalse(somebodyElses)
        XCTAssertFalse(nobodys)
        XCTAssertEqual(server.asked, [
            "/search/album?q=Queen Greatest Hits&limit=10",
            "/search/album?q=The Band Greatest Hits&limit=10",
            #"/ws/2/artist/?query="The Band"&limit=10&fmt=json"#,
        ])
        XCTAssertTrue(server.requests[0].lowercased().contains("accept-language: en\r\n"), server.requests[0])
    }

    func testAnAlbumNotFoundAsTaggedIsSearchedByItsPlainTitle() async throws {
        let (sources, server) = try await sources { path in
            path.contains("[FLAC]") ? Self.listing([]) : Self.albums(("The Wall", "Pink Floyd"))
        }
        let isFound = await hasCover(sources, "Pink Floyd", "The Wall (1979) [FLAC]")
        XCTAssertTrue(isFound)
        XCTAssertEqual(server.asked, [
            "/search/album?q=Pink Floyd The Wall (1979) [FLAC]&limit=10",
            "/search/album?q=Pink Floyd The Wall&limit=10",
        ])
    }

    func testAPlusInATitleIsSentAsOne() async throws {
        let (sources, server) = try await sources { _ in Self.albums(("+", "Ed Sheeran")) }
        let isFound = await hasCover(sources, "Ed Sheeran", "+")
        XCTAssertTrue(isFound)
        XCTAssertTrue(server.requests[0].hasPrefix("GET /search/album?q=Ed%20Sheeran%20%2B&limit=10 "), server.requests[0])
    }

    func testAnAlbumUnderItsArtistsOtherNameIsTheirsAndTheNamesAreAskedForOnce() async throws {
        let (sources, server) = try await sources { path in
            path.hasPrefix("/search/album")
                ? Self.albums(("First Love", "Hikaru Utada"), ("Distance", "Hikaru Utada")) : Self.named("宇多田ヒカル", "Hikaru Utada")
        }
        let first = await hasCover(sources, "宇多田ヒカル", "First Love")
        let second = await hasCover(sources, "宇多田ヒカル", "Distance")
        let known = await hasCover(sources, "ヒカル", "Distance", names: ["Hikaru Utada"])
        XCTAssertTrue(first && second && known)
        XCTAssertEqual(server.asked.count { $0.hasPrefix("/ws/2/") }, 1)
    }

    func testAPortraitIsTheArtistsOwn() async throws {
        let (sources, server) = try await sources { path in
            switch path {
            case let path where path.hasPrefix("/search/artist?q=أم كلثوم"):
                Self.listing([Self.artist("Fairuz", "f"), Self.artist("Umm Kulthum", "u")])
            case let path where path.hasPrefix("/search/artist?q=米津玄師"):
                Self.listing([Self.artist("米津玄師", ""), Self.artist("Kenshi Yonezu", "k")])
            case let path where path.hasPrefix("/search/artist?q=The Four Neighbours"):
                Self.listing([Self.artist("4 Non Blondes", "n")])
            case let path where path.hasPrefix("/search/artist?q=Pitbull"):
                Self.listing([Self.artist("Pitbull", "p")])
            case let path where path.hasPrefix("/search/artist"): Self.listing([])
            case let path where path.contains("أم كلثوم"): Self.named("أم كلثوم", "Oum Kalthoum", "Umm Kulthum")
            case let path where path.contains("米津玄師"): Self.named("米津玄師", "Kenshi Yonezu")
            default: Self.named("Good Neighbours")
            }
        }
        for (name, picture) in [
            ("أم كلثوم", "u"), ("米津玄師", "k"), ("The Four Neighbours", nil), ("Pitbull feat. Ke$ha", "p"), ("Midnight Owls", nil),
        ] {
            let portrait = try await sources.deezerPortrait(name)
            XCTAssertEqual(portrait, picture.map { "https://cdn/images/artist/\($0)/1000x1000.jpg" }, name)
        }
        let before = server.asked.count
        for name in ["Various Artists", "V.A.", "Unknown Artist", ""] {
            let portrait = try await sources.deezerPortrait(name)
            XCTAssertNil(portrait, name)
        }
        XCTAssertEqual(server.asked.count, before)
        XCTAssertFalse(server.asked.contains { $0.hasPrefix("/ws/2/") && $0.contains("Pitbull") })
    }

    func testARefusalOrALoginPageIsNeverAMiss() async throws {
        let quota = try await sources { _ in
            .init(body: #"{"error":{"type":"Exception","message":"Quota limit exceeded","code":4}}"#)
        }.sources
        let noCover = await failure { try await quota.deezerCover(artist: "Queen", album: "Jazz", names: []) }
        let noPortrait = await failure { try await quota.deezerPortrait("Queen") }
        XCTAssertEqual([noCover, noPortrait], [.rateLimited, .rateLimited])

        let puzzled = try await sources { _ in
            .init(body: #"{"error":{"type":"InvalidQueryException","message":"query","code":600}}"#)
        }.sources
        let unread = await failure { try await puzzled.deezerCover(artist: "Queen", album: "Jazz", names: []) }
        XCTAssertEqual(unread, .notFound)

        let portal = try await sources { _ in .init(type: "text/html", body: "<html>Sign in to the hotel's Wi-Fi</html>") }.sources
        let deezerPage = await failure { try await portal.deezerCover(artist: "Queen", album: "Jazz", names: []) }
        let musicBrainzPage = await failure { try await portal.musicBrainzRelease(artist: "Queen", album: "Jazz") }
        XCTAssertEqual([deezerPage, musicBrainzPage], [.transport, .transport])

        let busy = try await sources { path in
            switch path {
            case let path where path.hasPrefix("/search/album"): Self.albums(("Jazz", "Somebody"))
            case let path where path.hasPrefix("/search/artist"): Self.listing([Self.artist("Somebody", "s")])
            default: .init(status: 503, body: "")
            }
        }.sources
        let unnamedCover = await failure { try await busy.deezerCover(artist: "Queen", album: "Jazz", names: []) }
        let unnamedPortrait = await failure { try await busy.deezerPortrait("Queen") }
        XCTAssertEqual([unnamedCover, unnamedPortrait], [.rateLimited, .rateLimited])

        let gone = try await sources { _ in .missing }.sources
        let noFront = await failure { try await gone.coverArtArchive("release", "r") }
        XCTAssertEqual(noFront, .notFound)
    }

    func testAQuestionTooManyIsPutAgain() async throws {
        let refusals = Refusals(1)
        let (sources, server) = try await sources { _ in
            refusals.next()
                ? .init(body: #"{"error":{"type":"Exception","message":"Quota limit exceeded","code":4}}"#)
                : Self.albums(("Jazz", "Queen"))
        }
        let isFound = await hasCover(sources, "Queen", "Jazz")
        XCTAssertTrue(isFound)
        XCTAssertEqual(server.asked.count, 2)
    }

    func testABrokenArchiveIsLeftAloneAfterThreeCoversAndNobodyElseIs() async throws {
        let (sources, server) = try await sources { path in
            path.hasPrefix("/search/album") ? Self.albums(("Jazz", "Queen")) : .init(status: 500, body: "")
        }
        for _ in 0..<5 {
            let cover = await failure { try await sources.coverArtArchive("release", "r") }
            let isFound = await hasCover(sources, "Queen", "Jazz")
            XCTAssertEqual(cover, .rateLimited)
            XCTAssertTrue(isFound)
        }
        XCTAssertEqual(server.asked.count { $0.hasPrefix("/release/") }, 3)
    }

    func testMusicBrainzIsLeftAloneOnceItStaysBusyAndCoversKeepComing() async throws {
        let (sources, server) = try await sources { path in
            path.hasPrefix("/search/album") ? Self.albums(("Jazz", "Queen")) : .init(status: 503, body: "")
        }
        for _ in 0..<6 {
            let release = await failure { try await sources.musicBrainzRelease(artist: "Queen", album: "Jazz") }
            let isFound = await hasCover(sources, "Queen", "Jazz")
            XCTAssertEqual(release, .rateLimited)
            XCTAssertTrue(isFound)
        }
        XCTAssertEqual(server.asked.count { $0.hasPrefix("/ws/2/") }, 15)
    }

    func testLastFMSaysInItsCodesWhetherToComeBack() {
        XCTAssertEqual(LastFMService.failure(forAPIError: 6), .notFound)
        for code in [8, 11, 16, 29] { XCTAssertEqual(LastFMService.failure(forAPIError: code), .rateLimited, "\(code)") }
        for code in [4, 9, 10, 13, 26] { XCTAssertEqual(LastFMService.failure(forAPIError: code), .unauthorized, "\(code)") }
        XCTAssertEqual(LastFMService.failure(forAPIError: 2), .transport)
    }

    func testWhatLastFMSaysItselfCountsBeforeTheStatusItSaysItWith() {
        func refusal(_ body: String, _ status: Int) -> EnrichmentFailure? {
            LastFMService.refusal(in: Data(body.utf8), status: status)
        }
        XCTAssertNil(refusal(#"{"album":{}}"#, 200))
        XCTAssertEqual(refusal(#"{"error":6,"message":"Album not found"}"#, 200), .notFound)
        XCTAssertEqual(refusal(#"{"error":6,"message":"Album not found"}"#, 404), .notFound)
        XCTAssertEqual(refusal(#"{"error":29,"message":"Rate Limit Exceeded"}"#, 429), .rateLimited)
        XCTAssertEqual(refusal(#"{"error":8,"message":"Operation failed"}"#, 500), .rateLimited)
        XCTAssertEqual(refusal("<html>Bad gateway</html>", 502), .rateLimited)
        XCTAssertEqual(refusal("<html>Not found</html>", 404), .transport)
        XCTAssertEqual(refusal("<html>Sign in to the hotel's Wi-Fi</html>", 200), .transport)
    }
}

private nonisolated final class Refusals: @unchecked Sendable {
    private let lock = NSLock()
    private var left: Int

    init(_ count: Int) {
        left = count
    }

    func next() -> Bool {
        lock.withLock {
            left -= 1
            return left >= 0
        }
    }
}
