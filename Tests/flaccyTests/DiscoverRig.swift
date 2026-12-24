import FlaccyCore
import XCTest
@testable import flaccy

/// Discover as a test runs it: a server on this device, a library in memory and a clock that stands still, with everything it
/// keeps in a folder of its own.
@MainActor
final class DiscoverRig {
    let server: LoopbackServer
    let library = StandInLibrary()
    let memory: DiscoverMemory
    let suite = "DiscoverRig-\(UUID().uuidString)"
    let folder = DiscoverFixture.folder()
    var now: Date

    /// A person with an album by each of four artists, at noon on 24 December 2026.
    init() async throws {
        server = try LoopbackServer { DiscoverFixture.answer($0.path) }
        await server.start()
        memory = DiscoverMemory(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        now = try Self.moment(hour: 12)
        library.albums = (0..<4).map { DiscoverFixture.shelved($0, 0) }
    }

    static func moment(hour: Int, minute: Int = 0) throws -> Date {
        try XCTUnwrap(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 24, hour: hour, minute: minute)))
    }

    func store(country: String = "us", looksAfterLoansEvery: Duration = .seconds(60)) -> DiscoverStore {
        let address = URL(string: "http://127.0.0.1:\(server.port)")
        let client = DiscoverClient(baseURL: address, covers: address)
        return DiscoverStore(
            files: DiscoverFiles(client: client, folder: folder.appending(path: "files")),
            covers: DiscoverCovers(client: client, folder: folder.appending(path: "covers")),
            memory: memory, library: library, country: country, now: { [weak self] in self?.now ?? Date() }, looksAfterLoansEvery: looksAfterLoansEvery
        )
    }

    func clear() {
        server.stop()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
}
