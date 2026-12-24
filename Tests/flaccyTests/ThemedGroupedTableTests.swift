import FlaccyCore
import UIKit
import XCTest
@testable import flaccy

/// A painted theme reaches the pages and rows the system paints itself, not only what the app colors by name.
nonisolated final class ThemedGroupedTableTests: XCTestCase {

    @MainActor
    func testAGroupedPageStandsOnTheThemesPaperWithItsCards() throws {
        try wearing("liner-notes") { window in
            let page = GroupedPage()
            show(page, in: window)
            XCTAssertEqual(paint(page.tableView.backgroundColor, in: page.tableView), themed(.flaccyGroupedBackground, in: window))
            for row in 0..<GroupedPage.plainRows {
                XCTAssertEqual(try ground(of: row, on: page), themed(.flaccySecondaryGroupedBackground, in: window), "row \(row)")
            }
            page.tableView.reloadData()
            window.layoutIfNeeded()
            XCTAssertEqual(try ground(of: 0, on: page), themed(.flaccySecondaryGroupedBackground, in: window), "after a reload")
        }
    }

    @MainActor
    func testARowTheAppColoredItselfKeepsItsColor() throws {
        try wearing("liner-notes") { window in
            let page = GroupedPage()
            show(page, in: window)
            let clear = try XCTUnwrap(page.tableView.cellForRow(at: IndexPath(row: GroupedPage.clearRow, section: 0)))
            let colored = try XCTUnwrap(page.tableView.cellForRow(at: IndexPath(row: GroupedPage.coloredRow, section: 0)))
            XCTAssertEqual(clear.backgroundColor, .clear)
            XCTAssertEqual(colored.backgroundColor, .systemPurple)
        }
    }

    @MainActor
    func testAPressedRowKeepsTheSystemsGray() throws {
        try wearing("liner-notes") { window in
            let page = GroupedPage()
            show(page, in: window)
            let cell = try XCTUnwrap(page.tableView.cellForRow(at: IndexPath(row: 0, section: 0)))
            cell.setHighlighted(true, animated: false)
            window.layoutIfNeeded()
            XCTAssertNotEqual(try ground(of: 0, on: page), themed(.flaccySecondaryGroupedBackground, in: window))
            cell.setHighlighted(false, animated: false)
            window.layoutIfNeeded()
            XCTAssertEqual(try ground(of: 0, on: page), themed(.flaccySecondaryGroupedBackground, in: window))
        }
    }

    @MainActor
    func testTheRowsOfAListTakeThePagesColor() throws {
        try wearing("liner-notes") { window in
            let page = ListPage()
            show(page, in: window)
            let cell = try XCTUnwrap(page.list.visibleCells.first as? UICollectionViewListCell)
            let background = try XCTUnwrap(cell.backgroundConfiguration)
            XCTAssertEqual(
                paint(background.resolvedBackgroundColor(for: cell.tintColor), in: cell), themed(.flaccyBackground, in: window)
            )
        }
    }

    @MainActor
    func testTakingTheThemeOffGivesThePageItsOwnColorsBack() throws {
        try wearing("liner-notes") { window in
            let page = GroupedPage()
            show(page, in: window)
            AppTheme.shared.edit(animated: false) { $0.wear(pack: ThemeLibrary.defaultID) }
            AppTheme.shared.dress(window)
            window.layoutIfNeeded()
            XCTAssertEqual(paint(page.tableView.backgroundColor, in: page.tableView), themed(.systemGroupedBackground, in: window))
            XCTAssertEqual(try ground(of: 0, on: page), themed(.secondarySystemGroupedBackground, in: window))
        }
    }

    @MainActor
    private func wearing(_ pack: String, _ body: (UIWindow) throws -> Void) throws {
        try flaccyTests.wearing(pack) {
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
            AppTheme.shared.dress(window)
            defer { window.isHidden = true }
            try body(window)
        }
    }

    @MainActor
    private func show(_ page: UIViewController, in window: UIWindow) {
        window.rootViewController = page
        window.isHidden = false
        window.layoutIfNeeded()
    }

    @MainActor
    private func ground(of row: Int, on page: GroupedPage) throws -> [Int] {
        let cell = try XCTUnwrap(page.tableView.cellForRow(at: IndexPath(row: row, section: 0)))
        let background = try XCTUnwrap(cell.backgroundConfiguration)
        return paint(background.resolvedBackgroundColor(for: cell.tintColor), in: cell)
    }

    @MainActor
    private func themed(_ color: UIColor, in window: UIWindow) -> [Int] {
        paint(color, in: window)
    }

    @MainActor
    private func paint(_ color: UIColor?, in view: UIView) -> [Int] {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color?.resolvedColor(with: view.traitCollection).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue, alpha].map { Int(($0 * 255).rounded()) }
    }
}

private final class GroupedPage: UITableViewController {

    static let plainRows = 3
    static let clearRow = 3
    static let coloredRow = 4

    init() { super.init(style: .insetGrouped) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "colored")
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 5 }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let kind = indexPath.row < Self.plainRows ? "row" : "colored"
        let cell = tableView.dequeueReusableCell(withIdentifier: kind, for: indexPath)
        var content = UIListContentConfiguration.subtitleCell()
        content.text = "Row \(indexPath.row)"
        cell.contentConfiguration = content
        switch indexPath.row {
        case Self.clearRow: cell.backgroundColor = .clear
        case Self.coloredRow: cell.backgroundColor = .systemPurple
        default: break
        }
        return cell
    }
}

private final class ListPage: UIViewController, UICollectionViewDataSource {

    private(set) var list: UICollectionView!

    override func viewDidLoad() {
        super.viewDidLoad()
        var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
        configuration.backgroundColor = .clear
        list = UICollectionView(frame: view.bounds, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: configuration))
        list.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        list.register(UICollectionViewListCell.self, forCellWithReuseIdentifier: "row")
        list.dataSource = self
        view.addSubview(list)
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { 4 }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        collectionView.dequeueReusableCell(withReuseIdentifier: "row", for: indexPath)
    }
}
