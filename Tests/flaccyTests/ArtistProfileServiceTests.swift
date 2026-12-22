import FlaccyCore
import XCTest
@testable import flaccy

/// What an artist's page knows survives a day MusicBrainz does not answer. The Rust twin proves the same in
/// `linux/library/src/artist_profile.rs`.
nonisolated final class ArtistProfileServiceTests: XCTestCase {

    func testWhatWasKnownStandsWhenNobodyAnswersAndIsAskedAboutInAnHour() async throws {
        let mbid = "5b11f4ce-a62d-471e-81fc-a69a8278c7da"
        let server = try LoopbackServer { request in
            request.path.hasSuffix(mbid) ? .init(body: #"{"id":"\#(mbid)","name":"Nirvana","type":"Group"}"#) : nil
        }
        let broken = try LoopbackServer { _ in .init(status: 500, body: "") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for server in [server, broken] {
            await server.start()
            addTeardownBlock { server.stop() }
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        func service(_ server: LoopbackServer) -> ArtistProfileService {
            let client = MusicBrainzClient(address: "http://127.0.0.1:\(server.port)", line: RequestPacing.open)
            return ArtistProfileService(musicBrainz: client, directory: directory)
        }

        let start = Date(timeIntervalSince1970: 1_790_000_000)
        let later = start.addingTimeInterval(31 * 86_400)
        let first = await service(server).profile(artist: "Nirvana", mbid: mbid, records: [], now: start)
        XCTAssertEqual(first.outcome, .found)
        XCTAssertEqual(first.profile?.name, "Nirvana")

        let offline = service(broken)
        for (seconds, asked) in [(0.0, 1), (60, 1), (3_600, 2)] {
            let kept = await offline.profile(artist: "Nirvana", mbid: mbid, records: [], now: later.addingTimeInterval(seconds))
            XCTAssertEqual(kept.outcome, .found)
            XCTAssertEqual(kept.profile, first.profile)
            XCTAssertEqual(broken.asked.count, asked, "after \(seconds) s")
        }
        let unknown = await offline.profile(artist: "Nobody", mbid: nil, records: [], now: later)
        XCTAssertEqual(unknown.outcome, .failed)
        XCTAssertNil(unknown.profile)

        let asked = broken.asked.count
        for name in ["Unknown Artist", "Various Artists"] {
            let nobody = await offline.profile(artist: name, mbid: nil, records: ["Greatest Hits"], now: later)
            XCTAssertEqual(nobody.outcome, .missing)
        }
        XCTAssertEqual(broken.asked.count, asked)
    }
}
