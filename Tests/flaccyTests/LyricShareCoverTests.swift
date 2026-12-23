import FlaccyCore
import UIKit
import XCTest
@testable import flaccy

/// The cover on a shared lyric, which is often still being read from the library when the clip is opened.
nonisolated final class LyricShareCoverTests: XCTestCase {

    @MainActor private func session(cover: UIImage?) throws -> LyricShareSession {
        let lyrics = Lyrics(document: LyricsDocument(plain: "The harbour lights go out\nAnd I am still awake"))
        return try XCTUnwrap(LyricShareSession(
            title: "Harbour Lights", artist: "Meridian Wolde", fileURL: URL(fileURLWithPath: "/dev/null"),
            trackDuration: 200, lyrics: lyrics, artwork: cover, playbackTime: 0))
    }

    @MainActor private func cover(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
    }

    @MainActor func testACoverReadAfterTheClipOpensComesOntoTheCardWithItsColors() throws {
        let session = try session(cover: nil)
        XCTAssertNil(session.scene().artwork)
        let before = session.palette(for: .vivid)
        var redrawn = 0
        session.onChange = { redrawn += 1 }

        session.adopt(cover: cover(.systemRed))

        XCTAssertNotNil(session.scene().artwork)
        XCTAssertNotEqual(session.palette(for: .vivid), before)
        XCTAssertEqual(redrawn, 1)
    }

    @MainActor func testTheWholeCoverReplacesTheSmallOneTheClipOpenedWith() throws {
        let session = try session(cover: cover(.systemBlue))
        let before = session.palette(for: .vivid)

        session.adopt(cover: cover(.systemRed))

        XCTAssertNotEqual(session.palette(for: .vivid), before)
    }
}
