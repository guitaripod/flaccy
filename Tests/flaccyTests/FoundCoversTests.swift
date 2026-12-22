import FlaccyCore
import os
import UIKit
import XCTest
@testable import flaccy

/// Covers that are found, or changed, while the albums they belong to are on screen.
nonisolated final class FoundCoversTests: XCTestCase {

    @MainActor func testACoverThatWasAskedForInVainIsToldOf() async {
        let shelf = Shelf()
        let cache = AlbumArtworkCache(stored: shelf.cover)
        let changes = Changes(of: shelf.title)
        let none = await Self.thumbnail(of: shelf.title, from: cache)
        XCTAssertNil(none)
        XCTAssertTrue(cache.isKnownCoverless(shelf.title))

        shelf.put(.red)
        cache.coversFound(for: [(shelf.title, "Anybody")])
        cache.coversFound(for: [(shelf.title, "Anybody")])

        XCTAssertEqual(changes.count, 1)
        XCTAssertFalse(cache.isKnownCoverless(shelf.title))
        let found = await Self.thumbnail(of: shelf.title, from: cache)
        XCTAssertNotNil(found)
    }

    @MainActor func testACoverNobodyAskedForIsNotToldOf() {
        let shelf = Shelf()
        let cache = AlbumArtworkCache(stored: shelf.cover)
        let changes = Changes(of: shelf.title)

        cache.coversFound(for: [(shelf.title, "Anybody")])

        XCTAssertEqual(changes.count, 0)
    }

    @MainActor func testACoverStoredWhileItsAlbumIsBeingReadIsNotMissed() async {
        let shelf = Shelf()
        let (isReading, goOn) = (DispatchSemaphore(value: 0), DispatchSemaphore(value: 0))
        let cache = AlbumArtworkCache { title, artist in
            let cover = shelf.cover(title, artist)
            if cover == nil {
                isReading.signal()
                goOn.wait()
            }
            return cover
        }
        async let answer = Self.thumbnail(of: shelf.title, from: cache)
        await Task.detached { Self.wait(for: isReading) }.value

        shelf.put(.red)
        cache.coversFound(for: [(shelf.title, "Anybody")])
        goOn.signal()

        let image = await answer
        XCTAssertNotNil(image)
        XCTAssertFalse(cache.isKnownCoverless(shelf.title))
    }

    @MainActor func testAViewIsHandedTheCoverFoundForItsAlbum() async {
        let shelf = Shelf()
        let cache = AlbumArtworkCache(stored: shelf.cover)
        let view = Received()
        let feed = CoverFeed(from: cache) { view.images.append($0) }

        XCTAssertNil(feed.follow(title: shelf.title, artist: "Anybody"))
        XCTAssertTrue(feed.isReading)
        await until { view.images.count == 1 }
        XCTAssertNil(view.images.first ?? nil)
        XCTAssertFalse(feed.isReading)

        shelf.put(.red)
        cache.coversFound(for: [(shelf.title, "Anybody")])
        await until { view.images.count == 2 }
        XCTAssertNotNil(view.images.last ?? nil)
        XCTAssertIdentical(feed.follow(title: shelf.title, artist: "Anybody"), view.images.last ?? nil)
        XCTAssertEqual(shelf.reads, 2)
    }

    @MainActor func testAViewIsHandedTheCoverThatTookThePlaceOfTheOldOne() async {
        let shelf = Shelf()
        shelf.put(.red)
        let cache = AlbumArtworkCache(stored: shelf.cover)
        let view = Received()
        let feed = CoverFeed(from: cache) { view.images.append($0) }
        _ = feed.follow(title: shelf.title, artist: "Anybody")
        await until { view.images.count == 1 }
        let before = cache.replacements

        shelf.put(.blue)
        cache.invalidate(keys: [(shelf.title, "Anybody")])
        await until { view.images.count == 2 }

        XCTAssertNotNil(view.images[1])
        XCTAssertNotIdentical(view.images[0], view.images[1])
        XCTAssertEqual(cache.replacements, before + 1)
    }

    /// A cover is changed under the name its songs are stored with, and the album can be shown under another.
    @MainActor func testAChangedCoverIsReadAgainUnderEveryNameItsReleaseIsShownUnder() async {
        let shelf = Shelf()
        shelf.put(.red)
        let cache = AlbumArtworkCache(stored: shelf.cover)
        let before = await Self.thumbnail(of: shelf.title, by: "Noriko & Takahito", from: cache)

        shelf.put(.blue)
        cache.invalidate(keys: [("\(shelf.title) (Disc 1)", "Noriko/Takahito")])

        XCTAssertNil(cache.thumbnail(forAlbum: shelf.title, artist: "Noriko & Takahito"))
        let after = await Self.thumbnail(of: shelf.title, by: "Noriko & Takahito", from: cache)
        XCTAssertNotNil(before)
        XCTAssertNotNil(after)
        XCTAssertNotIdentical(before, after)
        XCTAssertIdentical(cache.thumbnail(forAlbum: shelf.title, artist: "Noriko & Takahito"), after)
    }

    @MainActor func testPageColoursAreNotThoseOfACoverThatWasReplaced() async {
        let page = "Page \(UUID().uuidString)"
        let red = await Self.colours(of: Self.picture(.red), on: page)
        let kept = await Self.colours(of: Self.picture(.blue), on: page)
        XCTAssertEqual(red, kept)

        AlbumArtworkCache.shared.invalidate(keys: [(page, "Anybody")])
        let blue = await Self.colours(of: Self.picture(.blue), on: page)
        XCTAssertNotEqual(red, blue)
    }

    @MainActor func testAViewThatMovedOnHearsNoMoreOfTheAlbumItShowed() async {
        let shelf = Shelf()
        let cache = AlbumArtworkCache(stored: shelf.cover)
        let view = Received()
        let feed = CoverFeed(from: cache) { view.images.append($0) }
        _ = feed.follow(title: shelf.title, artist: "Anybody")
        await until { view.images.count == 1 }

        feed.stop()
        shelf.put(.red)
        cache.coversFound(for: [(shelf.title, "Anybody")])
        _ = await Self.thumbnail(of: shelf.title, from: cache)

        XCTAssertEqual(view.images.count, 1)
        XCTAssertNotNil(feed.follow(title: shelf.title, artist: "Anybody"))
    }

    @MainActor private static func thumbnail(of title: String, by artist: String = "Anybody", from cache: AlbumArtworkCache) async -> UIImage? {
        await withCheckedContinuation { done in
            cache.loadThumbnail(forAlbum: title, artist: artist) { done.resume(returning: $0) }
        }
    }

    @MainActor private static func colours(of picture: UIImage, on page: String) async -> ArtworkPalette {
        await withCheckedContinuation { done in
            ArtworkPaletteExtractor.palette(for: picture, cacheKey: page, fallbackSeed: page) { done.resume(returning: $0) }
        }
    }

    fileprivate static func picture(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    @MainActor private func until(_ isDone: () -> Bool) async {
        for _ in 0..<200 where !isDone() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(isDone(), "Nothing arrived in two seconds")
    }

    private static func wait(for semaphore: DispatchSemaphore) {
        semaphore.wait()
    }
}

/// Where one album's cover is kept, once there is one.
nonisolated private final class Shelf: Sendable {
    let title = "Shelf \(UUID().uuidString)"
    private let state = OSAllocatedUnfairLock(initialState: (data: Data?.none, reads: 0))

    var reads: Int { state.withLock { $0.reads } }

    func put(_ color: UIColor) {
        let data = FoundCoversTests.picture(color).pngData()
        state.withLock { $0.data = data }
    }

    func cover(_ title: String, _ artist: String) -> Data? {
        guard title == self.title else { return nil }
        return state.withLock {
            $0.reads += 1
            return $0.data
        }
    }
}

@MainActor private final class Received {
    var images: [UIImage?] = []
}

/// How often screens were told that one album's cover is another now.
@MainActor private final class Changes {
    private(set) var count = 0
    private var observer: ArtworkChangeObserver?

    init(of title: String) {
        observer = ArtworkChangeObserver { [weak self] change in
            if change.concerns(title) { self?.count += 1 }
        }
    }
}
