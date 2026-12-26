import FlaccyCore
import FlaccyEngine
import UIKit
import XCTest
@testable import flaccy

/// The steps the background sheet takes when a person uses a picture of their own, the cover's colors, the slider and the
/// scope menu.
nonisolated final class PlayerBackdropStoreTests: XCTestCase {

    @MainActor private var directory: URL!
    @MainActor private var database: DatabaseManager!
    @MainActor private var store: PlayerBackdropStore!
    private let song = BackdropSubject(artist: "Radiohead", album: "In Rainbows", credit: "Radiohead")
    private let sameArtist = BackdropSubject(artist: "Radiohead", album: "Kid A", credit: "Radiohead")
    private let other = BackdropSubject(artist: "Burial", album: "Untrue", credit: "Burial")

    @MainActor override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("flaccy-backdrop-store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = try DatabaseManager(path: directory.appendingPathComponent("library.sqlite").path)
        store = PlayerBackdropStore(database: database)
    }

    @MainActor override func tearDown() async throws {
        store = nil
        database = nil
        try? FileManager.default.removeItem(at: directory)
    }

    @MainActor private func photo(_ width: CGFloat, _ height: CGFloat) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).jpegData(withCompressionQuality: 0.9) {
            UIColor.systemTeal.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    @MainActor private func waitUntil(_ what: String, _ holds: () throws -> Bool) async throws {
        for _ in 0..<300 {
            if try holds() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("Never happened: \(what)")
    }

    @MainActor private func useOwnPhoto(_ scope: BackdropScope) async throws {
        await store.use(photo(3000, 1500), scope: scope, strength: 50, of: song)
        try await waitUntil("the photo is kept") { try self.database.playerBackdropPicture(scope, of: self.song) != nil }
    }

    @MainActor func testAnOwnPhotoShowsAtOnceAndIsKeptNoLargerThanTheScreenNeeds() async throws {
        await store.use(photo(3000, 1500), scope: .artist, strength: 50, of: song)
        guard case .picture = await store.worn(for: song).scene else { return XCTFail("The photo is not shown") }
        try await waitUntil("the photo is kept") { try self.database.playerBackdropPicture(.artist, of: self.song) != nil }
        let kept = try XCTUnwrap(database.playerBackdropPicture(.artist, of: song).flatMap(UIImage.init(data:)))
        XCTAssertEqual(max(kept.size.width, kept.size.height), 2048)
        guard case .picture = await store.worn(for: sameArtist).scene else { return XCTFail("The artist's other album lacks it") }
        guard case .automatic = await store.worn(for: other).scene else { return XCTFail("Another artist wears it") }
    }

    @MainActor func testAFileThatIsNoPictureSaysSoAndChangesNothing() async throws {
        let said = expectation(forNotification: PlayerBackdropStore.didFail, object: nil)
        await store.use(Data("not a picture".utf8), scope: .artist, strength: 50, of: song)
        await fulfillment(of: [said], timeout: 5)
        XCTAssertNil(try database.playerBackdrop(for: song))
    }

    @MainActor func testColorsAndAutomaticReplaceAPhoto() async throws {
        try await useOwnPhoto(.artist)
        store.useColors(scope: .artist, of: song)
        guard case .colors = await store.worn(for: song).scene else { return XCTFail("The colors are not shown") }
        store.useAutomatic(scope: .artist, of: song)
        guard case .automatic = await store.worn(for: song).scene else { return XCTFail("Automatic is not back") }
        XCTAssertNil(try database.playerBackdropPicture(.artist, of: song))
    }

    @MainActor func testTheSliderIsKeptOnlyOnceTheFingerLifts() async throws {
        try await useOwnPhoto(.artist)
        let worn = await store.worn(for: song)
        store.setStrength(90, of: worn, for: song, saves: false)
        XCTAssertEqual(try database.playerBackdrop(for: song)?.strength, 50)
        store.setStrength(90, of: worn, for: song, saves: true)
        try await waitUntil("the strength is kept") { try self.database.playerBackdrop(for: self.song)?.strength == 90 }
    }

    @MainActor func testTheScopeMenuMovesThePictureToEverySong() async throws {
        try await useOwnPhoto(.artist)
        store.move(from: .artist, to: .everything, of: song)
        guard case .picture = await store.worn(for: other).scene else { return XCTFail("Another artist lacks it") }
        XCTAssertEqual(try database.playerBackdrop(for: song)?.scope, .everything)
    }
}
