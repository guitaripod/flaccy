import UIKit
import XCTest
@testable import flaccy

/// A tile of the Library's grids shows its cover as tall as it is wide, however large the picture
/// is, and casts its shadow from where the cover lies.
nonisolated final class CoverTileTests: XCTestCase {

    private static let pictureSides: [CGFloat] = [40, 480, 1600]

    @MainActor func testAnAlbumTilesCoverIsSquareWhateverSizeItsPictureHas() throws {
        let grid = TileGrid(count: Self.pictureSides.count) { (cell: AlbumCell, index) in
            cell.configure(with: Self.album(picture: Self.pictureSides[index]))
        }
        for tile in grid.tiles(width: 116) { try expectSquareCover(in: tile, width: 116) }
    }

    @MainActor func testASongTilesCoverIsSquareWhateverSizeItsPictureHas() throws {
        let grid = TileGrid(count: Self.pictureSides.count) { (cell: TrackGridCell, index) in
            cell.cover?.image = Self.picture(Self.pictureSides[index])
        }
        for tile in grid.tiles(width: 116) { try expectSquareCover(in: tile, width: 116) }
    }

    /// UIKit stretches the background of the cover a page grows out of over the whole page.
    @MainActor func testACoverHasNoBackgroundOnceItShowsAPicture() {
        let cover = CoverImageView()
        cover.backgroundColor = .lightGray
        XCTAssertEqual(cover.backgroundColor, .lightGray)
        cover.image = Self.picture(40)
        XCTAssertNil(cover.backgroundColor)
        cover.backgroundColor = .darkGray
        XCTAssertNil(cover.backgroundColor)
        cover.image = UIImage(systemName: "music.note")
        XCTAssertEqual(cover.backgroundColor, .darkGray)

        let mosaic = StackedArtworkMosaicView()
        for count in 0...4 {
            mosaic.setCovers(Array(repeating: Self.picture(40), count: count))
            XCTAssertNil(mosaic.artworkElement.backgroundColor, "\(count) covers")
        }
    }

    @MainActor func testATileWithoutAPictureIsAsLargeAsOneWithACover() throws {
        let grid = TileGrid(count: 1) { (cell: TrackGridCell, _) in
            cell.cover?.contentMode = .center
            cell.cover?.image = UIImage(systemName: "music.note")
        }
        for tile in grid.tiles(width: 116) { try expectSquareCover(in: tile, width: 116) }
    }

    @MainActor func testATilesShadowFollowsItsCoverToAnotherSize() throws {
        let grid = TileGrid(count: 1) { (cell: AlbumCell, _) in
            cell.configure(with: Self.album(picture: 480))
        }
        for width in [116.0, 180, 96] {
            for tile in grid.tiles(width: width) { try expectSquareCover(in: tile, width: width) }
        }
    }

    @MainActor private func expectSquareCover(in tile: UICollectionViewCell, width: CGFloat, line: UInt = #line) throws {
        let cover = try XCTUnwrap(tile.cover)
        let host = try XCTUnwrap(cover.superview)
        let picture = "a picture \(cover.image?.size.width ?? 0) wide in a column of \(width)"
        XCTAssertEqual(cover.bounds.width, width, accuracy: 0.5, picture, line: line)
        XCTAssertEqual(cover.bounds.height, width, accuracy: 0.5, picture, line: line)
        let shadow = try XCTUnwrap(host.layer.shadowPath).boundingBoxOfPath
        XCTAssertEqual(shadow.minX, cover.frame.minX, accuracy: 0.5, picture, line: line)
        XCTAssertEqual(shadow.minY, cover.frame.minY, accuracy: 0.5, picture, line: line)
        XCTAssertEqual(shadow.width, cover.frame.width, accuracy: 0.5, picture, line: line)
        XCTAssertEqual(shadow.height, cover.frame.height, accuracy: 0.5, picture, line: line)
    }

    @MainActor private static func album(picture side: CGFloat) -> Album {
        Album(title: "Paper Boats", artist: "Linnea Sol", artwork: picture(side), tracks: [], year: nil, genre: nil)
    }

    @MainActor private static func picture(_ side: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }
}

/// Tiles sized by a grid like the Library's: as wide as their column, as tall as they ask to be.
@MainActor
private final class TileGrid<Cell: UICollectionViewCell> {

    private let view: UICollectionView
    private let source: UICollectionViewDiffableDataSource<Int, Int>

    init(count: Int, configure: @escaping (Cell, Int) -> Void) {
        view = UICollectionView(frame: CGRect(x: 0, y: 0, width: 400, height: 1200), collectionViewLayout: UICollectionViewFlowLayout())
        let registration = UICollectionView.CellRegistration<Cell, Int> { cell, _, index in configure(cell, index) }
        source = UICollectionViewDiffableDataSource(collectionView: view) { view, indexPath, index in
            view.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: index)
        }
        var snapshot = NSDiffableDataSourceSnapshot<Int, Int>()
        snapshot.appendSections([0])
        snapshot.appendItems(Array(0..<count))
        source.applySnapshotUsingReloadData(snapshot)
    }

    func tiles(width: CGFloat) -> [UICollectionViewCell] {
        let size = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .estimated(180))
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        view.setCollectionViewLayout(UICollectionViewCompositionalLayout(section: NSCollectionLayoutSection(group: group)), animated: false)
        view.layoutIfNeeded()
        return view.visibleCells
    }
}

private extension UIView {

    /// The picture that was made a cover, wherever it lies inside this view.
    var cover: UIImageView? {
        if let picture = self as? UIImageView, picture.coverShaper != nil { return picture }
        return subviews.lazy.compactMap(\.cover).first
    }
}
