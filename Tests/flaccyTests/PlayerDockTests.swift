import UIKit
import XCTest
@testable import flaccy

nonisolated final class PlayerDockTests: XCTestCase {

    @MainActor private func shadows(of container: PlayerContainerViewController) -> [UIView] {
        container.view.subviews.filter { !$0.isHidden && $0.alpha > 0 && $0.layer.shadowOpacity > 0 }
    }

    @MainActor func testNothingIsDrawnAboveTheTabBarUntilASongPlays() {
        let container = PlayerContainerViewController()
        container.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        container.view.layoutIfNeeded()
        XCTAssertTrue(shadows(of: container).isEmpty)

        container.syncDock(track: song, isPlaying: true)
        container.view.layoutIfNeeded()
        XCTAssertEqual(shadows(of: container).count, 1)
    }

    @MainActor func testTheTabBarsAccessoryLeavesTheCardHidden() {
        let container = PlayerContainerViewController()
        container.externalDockPresent = { true }
        container.externalDockFrame = { CGRect(x: 20, y: 740, width: 362, height: 48) }
        container.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        container.syncDock(track: song, isPlaying: true)
        container.view.setNeedsLayout()
        container.view.layoutIfNeeded()
        XCTAssertTrue(shadows(of: container).isEmpty)
    }

    private var song: Track {
        Track(
            fileURL: URL(fileURLWithPath: "/tmp/Harbor.flac"), title: "Harbor", artist: "Aurelia Vance", albumTitle: "Night Ferry",
            albumArtist: nil, trackNumber: 1, duration: 200, artwork: nil, dbID: nil
        )
    }
}
