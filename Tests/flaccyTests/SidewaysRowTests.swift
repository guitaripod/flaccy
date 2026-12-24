import UIKit
import XCTest
@testable import flaccy

nonisolated final class SidewaysRowTests: XCTestCase {

    /// A row of blocks of the given widths, laid out `width` points wide.
    @MainActor
    private func row(_ widths: [CGFloat], width: CGFloat, inset: CGFloat = 0, rightToLeft: Bool) -> (scroll: SidewaysRow, blocks: UIStackView) {
        let blocks = UIStackView(arrangedSubviews: widths.map(block))
        blocks.spacing = 8
        let scroll = SidewaysRow(blocks, inset: inset)
        for view in [scroll, blocks] { view.semanticContentAttribute = rightToLeft ? .forceRightToLeft : .forceLeftToRight }
        scroll.heightAnchor.constraint(equalToConstant: 30).isActive = true
        let host = UIView(frame: CGRect(x: 0, y: 0, width: width, height: 30))
        host.semanticContentAttribute = scroll.semanticContentAttribute
        host.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: host.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: host.trailingAnchor),
        ])
        addTeardownBlock { @MainActor in _ = host }
        lay(host)
        return (scroll, blocks)
    }

    @MainActor
    private func block(_ width: CGFloat) -> UIView {
        let block = UIView()
        block.widthAnchor.constraint(equalToConstant: width).isActive = true
        return block
    }

    @MainActor
    private func lay(_ view: UIView) {
        view.setNeedsLayout()
        view.layoutIfNeeded()
        view.subviews.forEach { $0.layoutIfNeeded() }
    }

    /// Where a block shows, measured from the row's left end.
    @MainActor
    private func place(_ index: Int, in row: (scroll: SidewaysRow, blocks: UIStackView)) -> CGRect {
        let block = row.blocks.arrangedSubviews[index]
        return block.convert(block.bounds, to: row.scroll.superview)
    }

    @MainActor
    func testALongRowOpensOnItsFirstItemInEitherDirection() {
        let left = row([120, 120, 120, 120], width: 300, inset: 16, rightToLeft: false)
        XCTAssertEqual(place(0, in: left).minX, 16)
        let right = row([120, 120, 120, 120], width: 300, inset: 16, rightToLeft: true)
        XCTAssertEqual(place(0, in: right).maxX, 300 - 16)
        XCTAssertLessThan(place(3, in: right).maxX, 0)
    }

    @MainActor
    func testAShortRowLiesWhereReadingStartsAndKeepsItsOwnWidths() {
        let left = row([60, 80], width: 300, inset: 16, rightToLeft: false)
        XCTAssertEqual(place(0, in: left), CGRect(x: 16, y: 0, width: 60, height: 30))
        let right = row([60, 80], width: 300, inset: 16, rightToLeft: true)
        XCTAssertEqual(place(0, in: right), CGRect(x: 300 - 16 - 60, y: 0, width: 60, height: 30))
        XCTAssertEqual(place(1, in: right).width, 80)
        XCTAssertEqual(right.scroll.contentSize.width, 300)
    }

    @MainActor
    func testARowNobodyMovedStaysOnItsFirstItemWhenItGrows() {
        let row = row([120, 120, 120], width: 300, rightToLeft: true)
        XCTAssertEqual(place(0, in: row).maxX, 300)
        for width in [90.0, 200] { row.blocks.addArrangedSubview(block(width)) }
        lay(row.scroll.superview!)
        XCTAssertEqual(place(0, in: row).maxX, 300)
        for width in [420.0, 260] {
            row.scroll.superview!.frame.size.width = width
            lay(row.scroll.superview!)
            XCTAssertEqual(place(0, in: row).maxX, width)
        }
    }

    @MainActor
    func testARowSomeoneMovedStaysWhereTheyLeftIt() {
        let row = row([120, 120, 120, 120], width: 300, rightToLeft: true)
        row.scroll.contentOffset.x -= 70
        lay(row.scroll.superview!)
        let before = place(1, in: row).maxX
        row.blocks.addArrangedSubview(block(150))
        lay(row.scroll.superview!)
        XCTAssertEqual(place(1, in: row).maxX, before)
    }

    @MainActor
    func testPagesStayOnTheirPageWhenTheWidthChanges() {
        for rightToLeft in [false, true] {
            let pages = UIStackView(arrangedSubviews: (0..<5).map { _ in UIView() })
            pages.distribution = .fillEqually
            let scroll = SidewaysRow(pages)
            scroll.isPagingEnabled = true
            for page in pages.arrangedSubviews { page.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor).isActive = true }
            let host = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 500))
            for view in [scroll, pages, host] { view.semanticContentAttribute = rightToLeft ? .forceRightToLeft : .forceLeftToRight }
            host.addSubview(scroll)
            NSLayoutConstraint.activate([
                scroll.topAnchor.constraint(equalTo: host.topAnchor), scroll.bottomAnchor.constraint(equalTo: host.bottomAnchor),
                scroll.leadingAnchor.constraint(equalTo: host.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            ])
            lay(host)
            XCTAssertEqual(scroll.travelled, 0)
            XCTAssertEqual(pages.arrangedSubviews[0].convert(CGPoint.zero, to: host).x, 0)
            scroll.travel(to: 600, animated: false)
            lay(host)
            XCTAssertEqual(pages.arrangedSubviews[2].convert(CGPoint.zero, to: host).x, 0)
            for width in [420.0, 250] {
                host.frame.size.width = width
                lay(host)
                XCTAssertEqual(scroll.travelled, width * 2, "\(rightToLeft) \(width)")
                XCTAssertEqual(pages.arrangedSubviews[2].convert(CGPoint.zero, to: host).x, 0)
            }
        }
    }

    @MainActor
    func testAFingerFindsTheItemUnderItWhicheverWayTheRowRuns() throws {
        for rightToLeft in [false, true] {
            for width in [300.0, 900] {
                let row = row([120, 60, 180, 120], width: width, rightToLeft: rightToLeft)
                let host = try XCTUnwrap(row.scroll.superview)
                for (index, item) in row.blocks.arrangedSubviews.enumerated() {
                    let shown = place(index, in: row)
                    for x in [shown.minX - 3, shown.minX + 1, shown.midX, shown.maxX - 1, shown.maxX + 3] {
                        XCTAssertIdentical(row.blocks.item(nearestTo: CGPoint(x: x, y: 5), in: host), item, "\(rightToLeft) \(width) \(index) \(x)")
                    }
                }
                let items = row.blocks.arrangedSubviews
                XCTAssertIdentical(row.blocks.item(nearestTo: CGPoint(x: -5_000, y: 5), in: host), rightToLeft ? items.last : items.first)
                XCTAssertIdentical(row.blocks.item(nearestTo: CGPoint(x: 5_000, y: 5), in: host), rightToLeft ? items.first : items.last)
            }
        }
    }

    @MainActor
    func testChipsAreAsWideAsTheirOwnWords() throws {
        let header = ArtistSectionHeaderView(frame: CGRect(x: 0, y: 0, width: 335, height: 90))
        header.configure(title: "Discography", chips: ["All", "Albums", "Singles & EPs"])
        lay(header)
        let row = try XCTUnwrap(descendants(of: header).compactMap { $0 as? SidewaysRow }.first)
        let chips = descendants(of: row).compactMap { $0 as? UIButton }
        XCTAssertEqual(chips.count, 3)
        for chip in chips {
            XCTAssertEqual(chip.frame.width, chip.sizeThatFits(CGSize(width: 1000, height: 100)).width, accuracy: 1, chip.configuration?.title ?? "")
        }
        XCTAssertLessThanOrEqual(row.contentSize.width, 335)
    }

    @MainActor
    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    @MainActor
    func testTheFilterRowShowsTheLitChipWithRoomBesideIt() throws {
        let chips = FilterChipsView(frame: CGRect(x: 0, y: 0, width: 200, height: 34))
        let filters = Array(LibraryFilter.allCases.prefix(5))
        chips.configure(filters: filters, selected: try XCTUnwrap(filters.last))
        lay(chips)
        let scroll = try XCTUnwrap(chips.subviews.compactMap { $0 as? SidewaysRow }.first)
        XCTAssertEqual(scroll.travelled, scroll.contentSize.width - 200, accuracy: 0.5)
        chips.setSelected(filters[0], animated: false)
        XCTAssertEqual(scroll.travelled, 0, accuracy: 0.5)
    }
}
