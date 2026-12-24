import UIKit
import XCTest
@testable import flaccy

nonisolated final class LargeTextTests: XCTestCase {

    private final class Size: @unchecked Sendable {
        var points: CGFloat = 14
    }

    /// A button whose words have grown keeps its width until it is asked again, on a page in sight and on one that is not.
    @MainActor func testAButtonIsMeasuredAgainOnceItsWordsHaveGrown() {
        let size = Size()
        var configuration = UIButton.Configuration.filled()
        configuration.title = "Popular"
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.systemFont(ofSize: size.points)
            return attributes
        }
        let button = UIButton(configuration: configuration)
        let row = UIStackView(arrangedSubviews: [button, UIView()])
        row.frame = CGRect(x: 0, y: 0, width: 320, height: 60)
        row.layoutIfNeeded()
        let before = button.frame.width
        size.points = 28
        row.measureButtonsAgain()
        row.layoutIfNeeded()
        XCTAssertGreaterThan(button.frame.width, before + 30)
    }

    private final class Heading: UICollectionReusableView {
        let title = UILabel()
        let button = UIButton()

        override init(frame: CGRect) {
            super.init(frame: frame)
            title.text = "Top Songs"
            let column = UIStackView(arrangedSubviews: [title, button])
            column.axis = .vertical
            column.translatesAutoresizingMaskIntoConstraints = false
            addSubview(column)
            NSLayoutConstraint.activate([
                column.topAnchor.constraint(equalTo: topAnchor),
                column.bottomAnchor.constraint(equalTo: bottomAnchor),
                column.leadingAnchor.constraint(equalTo: leadingAnchor),
                column.trailingAnchor.constraint(equalTo: trailingAnchor),
            ])
        }

        required init?(coder: NSCoder) { fatalError() }
    }

    /// A list keeps the height it once gave a heading, so a button grown inside it would take the room of the title above.
    @MainActor func testAHeadingInAListGrowsWithTheButtonInIt() throws {
        let size = Size()
        let kind = "heading"
        let layout = UICollectionViewCompositionalLayout { _, _ in
            let row = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(44))
            let section = NSCollectionLayoutSection(group: .vertical(layoutSize: row, subitems: [.init(layoutSize: row)]))
            section.boundarySupplementaryItems = [.init(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(44)), elementKind: kind, alignment: .top
            )]
            return section
        }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let list = UICollectionView(frame: window.bounds, collectionViewLayout: layout)
        window.addSubview(list)
        let rows = UICollectionView.CellRegistration<UICollectionViewCell, Int> { _, _, _ in }
        let headings = UICollectionView.SupplementaryRegistration<Heading>(elementKind: kind) { heading, _, _ in
            var configuration = UIButton.Configuration.filled()
            configuration.title = "Popular"
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = UIFont.systemFont(ofSize: size.points)
                return attributes
            }
            heading.button.configuration = configuration
        }
        let source = UICollectionViewDiffableDataSource<Int, Int>(collectionView: list) { list, index, item in
            list.dequeueConfiguredReusableCell(using: rows, for: index, item: item)
        }
        source.supplementaryViewProvider = { list, _, index in list.dequeueConfiguredReusableSupplementary(using: headings, for: index) }
        var snapshot = NSDiffableDataSourceSnapshot<Int, Int>()
        snapshot.appendSections([0])
        snapshot.appendItems([0])
        source.applySnapshotUsingReloadData(snapshot)
        list.layoutIfNeeded()
        let heading = try XCTUnwrap(list.supplementaryView(forElementKind: kind, at: IndexPath(item: 0, section: 0)) as? Heading)
        let before = heading.frame.height
        size.points = 44
        window.measureButtonsAgain()
        window.layoutIfNeeded()
        XCTAssertGreaterThan(heading.frame.height, before + 20)
        XCTAssertEqual(heading.title.frame.height, heading.title.intrinsicContentSize.height, accuracy: 0.5)
    }

    /// `addArrangedSubview` alone lists a view from a stack inside the stack and leaves it where it is.
    @MainActor func testAStackTakesAViewFromAStackInsideIt() {
        let moving = UIView()
        let inner = UIStackView(arrangedSubviews: [UIView(), moving])
        let outer = UIStackView(arrangedSubviews: [inner])
        outer.takeIn(moving)
        XCTAssertEqual(outer.arrangedSubviews, [inner, moving])
        XCTAssertIdentical(moving.superview, outer)
        XCTAssertEqual(inner.arrangedSubviews.count, 1)
        inner.takeIn(moving, at: 0)
        XCTAssertIdentical(inner.arrangedSubviews.first, moving)
        XCTAssertEqual(outer.arrangedSubviews, [inner])
    }

    @MainActor func testAThemesChoiceStandsUnderItsTitleOnlyAtTheAccessibilityTextSizes() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let cell = ThemeChoiceCell(style: .default, reuseIdentifier: nil)
        window.addSubview(cell)
        cell.configure(title: "Corners", options: ["Theme's Choice", "Round"], selected: 1, themesValue: nil) { _ in }
        for (size, value) in [(UIContentSizeCategory.extraExtraLarge, nil), (.accessibilityLarge, "Round"), (.large, nil)] {
            window.traitOverrides.preferredContentSizeCategory = size
            window.updateTraitsIfNeeded()
            cell.updateTraitsIfNeeded()
            XCTAssertEqual((cell.contentConfiguration as? UIListContentConfiguration)?.secondaryText, value, size.rawValue)
        }
    }

    @MainActor func testALabelTakesItsExtraLinesOnlyAtTheAccessibilityTextSizes() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let label = UILabel()
        label.setLines(1, large: 3)
        window.addSubview(label)
        for (size, lines) in [(UIContentSizeCategory.extraExtraExtraLarge, 1), (.accessibilityMedium, 3), (.large, 1)] {
            window.traitOverrides.preferredContentSizeCategory = size
            window.updateTraitsIfNeeded()
            label.updateTraitsIfNeeded()
            XCTAssertEqual(label.numberOfLines, lines, size.rawValue)
        }
    }
}
