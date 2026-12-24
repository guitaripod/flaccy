import UIKit
import XCTest
@testable import flaccy

nonisolated final class ListKeyboardFocusTests: XCTestCase {

    /// Six covers in lines of three on a page that is shown, and the ones the keys opened.
    @MainActor
    private final class Covers: NSObject, UICollectionViewDataSource, UICollectionViewDelegate {
        let grid: UICollectionView
        private let window: UIWindow
        private(set) var opened: [Int] = []

        init(reading: UITraitEnvironmentLayoutDirection) throws {
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            window = UIWindow(windowScene: scene)
            let third = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1 / 3), heightDimension: .fractionalHeight(1))
            let line = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(100))
            let covers = NSCollectionLayoutGroup.horizontal(layoutSize: line, subitems: [NSCollectionLayoutItem(layoutSize: third)])
            let layout = UICollectionViewCompositionalLayout(section: NSCollectionLayoutSection(group: covers))
            grid = UICollectionView(frame: CGRect(x: 0, y: 0, width: 300, height: 400), collectionViewLayout: layout)
            super.init()
            grid.semanticContentAttribute = reading == .rightToLeft ? .forceRightToLeft : .forceLeftToRight
            window.traitOverrides.layoutDirection = reading
            grid.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "cover")
            grid.dataSource = self
            grid.delegate = self
            window.addSubview(grid)
            window.isHidden = false
            window.layoutIfNeeded()
        }

        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { 6 }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            collectionView.dequeueReusableCell(withReuseIdentifier: "cover", for: indexPath)
        }

        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) { opened.append(indexPath.item) }

        /// Where the keys stand after these, by opening the cover under them.
        func place(after keys: [String]) -> Int? {
            let focus = ListKeyboardFocus(collectionView: grid)
            for key in keys + ["\r"] {
                focus.handle(UIKeyCommand(title: "", action: #selector(NSObject.description), input: key))
            }
            return opened.last
        }

        /// Where a cover stands on screen. A compositional layout counts its frames from the left in every language and UIKit
        /// turns the whole grid round for one read from the right, so a cell's own frame does not say.
        func middle(of item: Int) -> CGFloat? {
            grid.cellForItem(at: IndexPath(item: item, section: 0)).map { $0.convert($0.bounds, to: window).midX }
        }
    }

    @MainActor
    func testTheLeftKeyMovesTheRingLeftInAGridReadFromTheRight() throws {
        let covers = try Covers(reading: .rightToLeft)
        let place = try XCTUnwrap(covers.place(after: [UIKeyCommand.inputDownArrow, UIKeyCommand.inputLeftArrow]))
        XCTAssertEqual(place, 1)
        XCTAssertLessThan(try XCTUnwrap(covers.middle(of: place)), try XCTUnwrap(covers.middle(of: 0)))
        XCTAssertEqual(covers.place(after: [UIKeyCommand.inputDownArrow, UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow]), 0)
    }

    @MainActor
    func testTheRightKeyMovesTheRingRightInAGridReadFromTheLeft() throws {
        let covers = try Covers(reading: .leftToRight)
        let place = try XCTUnwrap(covers.place(after: [UIKeyCommand.inputDownArrow, UIKeyCommand.inputRightArrow]))
        XCTAssertEqual(place, 1)
        XCTAssertGreaterThan(try XCTUnwrap(covers.middle(of: place)), try XCTUnwrap(covers.middle(of: 0)))
        XCTAssertEqual(covers.place(after: [UIKeyCommand.inputDownArrow, UIKeyCommand.inputDownArrow]), 3)
    }

    @MainActor
    func testTheHeldKeysNameTheArrowsByWhereTheyLead() {
        let fromTheLeft = UIKeyCommand.sidewaysArrows(in: .leftToRight)
        XCTAssertEqual(fromTheLeft.back, UIKeyCommand.inputLeftArrow)
        XCTAssertEqual(fromTheLeft.onward, UIKeyCommand.inputRightArrow)
        let fromTheRight = UIKeyCommand.sidewaysArrows(in: .rightToLeft)
        XCTAssertEqual(fromTheRight.back, UIKeyCommand.inputRightArrow)
        XCTAssertEqual(fromTheRight.onward, UIKeyCommand.inputLeftArrow)
        let commands = ListKeyboardFocus.keyCommands(action: #selector(NSObject.description))
        let app = UIKeyCommand.sidewaysArrows(in: UIApplication.shared.userInterfaceLayoutDirection)
        XCTAssertEqual(commands.map(\.input), [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, app.back, app.onward, "\r"])
    }
}
