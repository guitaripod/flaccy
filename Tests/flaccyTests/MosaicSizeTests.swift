import UIKit
import XCTest
@testable import flaccy

/// A page says how large its mosaic is. The covers arrive after the page was measured, so a cover that pushed for a size
/// of its own moved the buttons under it onto the first songs.
nonisolated final class MosaicSizeTests: XCTestCase {

    @MainActor private func cover(side: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    @MainActor func testCoversDoNotChangeTheSizeOfTheirMosaic() {
        let page = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let mosaic = StackedArtworkMosaicView()
        mosaic.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(mosaic)
        let wished = mosaic.widthAnchor.constraint(equalToConstant: 200)
        wished.priority = .defaultHigh
        NSLayoutConstraint.activate([
            mosaic.topAnchor.constraint(equalTo: page.topAnchor),
            mosaic.centerXAnchor.constraint(equalTo: page.centerXAnchor),
            mosaic.widthAnchor.constraint(lessThanOrEqualTo: page.widthAnchor),
            mosaic.heightAnchor.constraint(equalTo: mosaic.widthAnchor),
            wished,
        ])
        for (count, side) in [(0, 0), (1, 600), (2, 600), (3, 600), (4, 600), (4, 40), (1, 40)] as [(Int, CGFloat)] {
            mosaic.setCovers((0..<count).map { _ in cover(side: side) })
            page.layoutIfNeeded()
            XCTAssertEqual(mosaic.bounds.size, CGSize(width: 200, height: 200), "\(count) covers of \(side)")
        }
    }
}
