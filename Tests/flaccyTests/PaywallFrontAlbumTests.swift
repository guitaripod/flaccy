import CoreGraphics
import XCTest
@testable import flaccy

/// The line under the paywall's hero names the album in front with the listener's own plays, in the words the
/// proof card already uses, and falls back to the artist while nothing is counted.
nonisolated final class PaywallFrontAlbumTests: XCTestCase {

    private func album(_ title: String, by artist: String, plays: Int) throws -> PaywallCover.Art {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return PaywallCover.Art(image: try XCTUnwrap(context.makeImage()), albumTitle: title, artist: artist, playCount: plays)
    }

    @MainActor func testAnAlbumWithPlaysIsNamedWithItsCount() throws {
        let words = PaywallFrontAlbumView.words(for: try album("Immunity", by: "Jon Hopkins", plays: 6))
        XCTAssertEqual(words.title, "Immunity")
        XCTAssertEqual(words.detail, PaywallCopy.proofLine(.playsCounted(6)))
        XCTAssertEqual(PaywallFrontAlbumView.words(for: try album("II", by: "Moderat", plays: 1)).detail, PaywallCopy.proofLine(.playsCounted(1)))
    }

    @MainActor func testAnAlbumWithNoPlayCountedIsNamedWithItsArtist() throws {
        XCTAssertEqual(PaywallFrontAlbumView.words(for: try album("LP5", by: "Apparat", plays: 0)).detail, "Apparat")
    }

    @MainActor func testTheLineSaysNothingAndTakesNoTapUntilAnAlbumIsInFront() throws {
        let line = PaywallFrontAlbumView()
        XCTAssertFalse(line.isUserInteractionEnabled)
        XCTAssertFalse(line.isAccessibilityElement)
        line.show(try album("Immunity", by: "Jon Hopkins", plays: 6))
        XCTAssertTrue(line.isUserInteractionEnabled)
        XCTAssertEqual(line.accessibilityLabel, "Immunity, " + PaywallCopy.proofLine(.playsCounted(6)))
        line.show(nil)
        XCTAssertFalse(line.isUserInteractionEnabled)
    }
}
