import UIKit
import XCTest
@testable import flaccy

nonisolated final class ButtonRowTests: XCTestCase {

    @MainActor
    private func row(at category: UIContentSizeCategory) -> ButtonRow {
        let titles = ["Datenschutzrichtlinie", "Nutzungsbedingungen"]
        let buttons = titles.map { title in
            var configuration = UIButton.Configuration.plain()
            configuration.title = title
            let button = WholeWordButton(configuration: configuration)
            button.titleFont = { .scaled(.footnote, size: 13, weight: .regular) }
            return button
        }
        let row = ButtonRow(buttons, spacing: 12, distribution: .fill)
        row.alignment = .center
        row.traitOverrides.preferredContentSizeCategory = category
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 568))
        window.addSubview(row)
        row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: window.centerXAnchor),
            row.widthAnchor.constraint(lessThanOrEqualTo: window.widthAnchor),
            row.topAnchor.constraint(equalTo: window.topAnchor),
        ])
        window.isHidden = false
        row.updateTraitsIfNeeded()
        window.layoutIfNeeded()
        return row
    }

    @MainActor
    func testButtonsStandSideBySideAtTheUsualTextSizes() {
        XCTAssertEqual(row(at: .large).axis, .horizontal)
        XCTAssertEqual(row(at: .extraExtraExtraLarge).axis, .horizontal)
    }

    @MainActor
    func testButtonsStandOneUnderTheOtherAtTheAccessibilityTextSizes() {
        let row = row(at: .accessibilityExtraLarge)
        XCTAssertEqual(row.axis, .vertical)
        let frames = row.arrangedSubviews.map(\.frame)
        XCTAssertGreaterThanOrEqual(frames[1].minY, frames[0].maxY)
    }

    @MainActor
    func testATextSizeChangedWhileTheRowIsOnScreenTurnsIt() {
        let row = row(at: .large)
        row.traitOverrides.preferredContentSizeCategory = .accessibilityMedium
        row.updateTraitsIfNeeded()
        XCTAssertEqual(row.axis, .vertical)
        row.traitOverrides.preferredContentSizeCategory = .large
        row.updateTraitsIfNeeded()
        XCTAssertEqual(row.axis, .horizontal)
    }
}
