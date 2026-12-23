import UIKit
import XCTest
@testable import flaccy

/// The words under a section are all there at every width. The label a table makes by itself loses the end of the Russian
/// ones at nine of these widths, though only in an app that runs in Russian: `xcodebuild test -testLanguage ru` shows it.
nonisolated final class SectionFooterTests: XCTestCase {

    @MainActor
    private final class OneSection: NSObject, UITableViewDataSource, UITableViewDelegate {
        let words: String?

        init(words: String?) {
            self.words = words
        }

        func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 1 }

        func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell { UITableViewCell() }

        func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { words }

        func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
            tableView.sectionFooter(section)
        }
    }

    private static let words = [
        "Удаляет все песни, хранящиеся здесь, чтобы освободить место. Песни на серверах, плейлисты и история прослушивания остаются.",
        "Löscht alle hier gespeicherten Titel, um Platz freizugeben. Titel auf Servern, Playlists und der Wiedergabeverlauf bleiben erhalten.",
        "ここに保存されている曲をすべて削除して空き容量を増やします。サーバー上の曲、プレイリスト、再生履歴は残ります。",
        "One line",
    ]

    @MainActor
    func testEveryFooterHasRoomForAllItsWords() throws {
        for words in Self.words {
            for width in stride(from: CGFloat(320), through: 440, by: 1) {
                let label = try XCTUnwrap(footerLabel(OneSection(words: words), width: width))
                XCTAssertEqual(label.text, words)
                XCTAssertLessThan(Self.missingHeight(of: label), 1, "\(words.prefix(20)) at \(width)")
            }
        }
    }

    @MainActor
    func testASectionWithoutWordsHasNoFooterOfItsOwn() {
        for words in [nil, ""] {
            let section = OneSection(words: words)
            let table = UITableView(frame: CGRect(x: 0, y: 0, width: 375, height: 600), style: .insetGrouped)
            table.dataSource = section
            XCTAssertNil(table.sectionFooter(0))
        }
    }

    @MainActor
    private func footerLabel(_ section: OneSection, width: CGFloat) -> UILabel? {
        let table = UITableView(frame: CGRect(x: 0, y: 0, width: width, height: 600), style: .insetGrouped)
        table.dataSource = section
        table.delegate = section
        table.reloadData()
        table.layoutIfNeeded()
        table.footerView(forSection: 0)?.layoutIfNeeded()
        return table.footerView(forSection: 0).flatMap { Self.label(in: $0) }
    }

    @MainActor
    private static func label(in view: UIView) -> UILabel? {
        (view as? UILabel) ?? view.subviews.lazy.compactMap { label(in: $0) }.first
    }

    /// How much higher `label` would have to be, asked of a label of its own, since one that was measured before gives the
    /// answer it gave then.
    @MainActor
    private static func missingHeight(of label: UILabel) -> CGFloat {
        let fresh = UILabel()
        fresh.numberOfLines = 0
        fresh.font = label.font
        fresh.text = label.text
        return fresh.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height - label.bounds.height
    }
}
