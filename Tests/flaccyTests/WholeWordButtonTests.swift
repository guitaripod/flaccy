import FlaccyCore
import UIKit
import XCTest
@testable import flaccy

/// A button that draws its title smaller has to come to rest at any width: one that asks for less room because its title
/// is small is given less, and draws it smaller still.
nonisolated final class WholeWordButtonTests: XCTestCase {

    /// A row that lets its buttons go after more passes than any layout needs, so a button that never rests fails a test
    /// and does not hang it.
    private final class PatientRow: UIStackView {
        var passes = 0

        override func layoutSubviews() {
            super.layoutSubviews()
            passes += 1
            if passes > 200 { arrangedSubviews.forEach { $0.removeFromSuperview() } }
        }
    }

    private static let rows = [
        ["100% lossless", "5 hi-res", "1.2 GB"],
        ["95 % verlustfrei", "86 Hi-Res", "67,9 MB"],
        ["Abspielen", "Zufällig"],
        ["Zu Voreinstellungen hinzufügen", "Hinzufügen und verwenden"],
        ["Odtwórz", "Losowo", "Wybierz"],
    ]

    @MainActor func testARowOfButtonsComesToRestAtEveryWidth() throws {
        let window = try makeWindow()
        defer { window.isHidden = true }
        for titles in Self.rows {
            for (lines, distribution) in [(1, UIStackView.Distribution.fill), (2, .fill), (2, .fillEqually), (0, .fillProportionally)] {
                for symbolYields in [false, true] {
                    for width in stride(from: CGFloat(96), through: 372, by: 23) {
                        let row = PatientRow(arrangedSubviews: titles.map { button($0, lines: lines, symbolYields: symbolYields) })
                        row.spacing = 8
                        row.distribution = distribution
                        if distribution == .fill { row.addArrangedSubview(UIView()) }
                        show(row, in: window, width: width)
                        XCTAssertLessThan(row.passes, 20, "\(titles) on \(lines) lines at \(width), \(distribution.rawValue)")
                        row.removeFromSuperview()
                    }
                }
            }
        }
    }

    @MainActor func testAButtonAtItsOwnWidthKeepsItsFullSize() throws {
        let window = try makeWindow()
        defer { window.isHidden = true }
        for title in Self.rows.joined() {
            let button = button(title, lines: 1, symbolYields: false)
            let row = PatientRow(arrangedSubviews: [button, UIView()])
            show(row, in: window, width: 372)
            XCTAssertEqual(try drawnSize(of: button), 15, accuracy: 0.01, title)
            row.removeFromSuperview()
        }
    }

    @MainActor func testAWordWiderThanTheButtonIsDrawnSmaller() throws {
        let window = try makeWindow()
        defer { window.isHidden = true }
        let button = button("Voreinstellungen", lines: 2, symbolYields: false)
        let row = PatientRow(arrangedSubviews: [button])
        let width = show(row, in: window, width: 120)
        let size = try drawnSize(of: button)
        XCTAssertLessThan(size, 15)
        XCTAssertGreaterThanOrEqual(size, 15 * 0.7 - 0.01)

        width.constant = 300
        window.layoutIfNeeded()
        XCTAssertEqual(try drawnSize(of: button), 15, accuracy: 0.01)
    }

    @MainActor private func button(_ title: String, lines: Int, symbolYields: Bool) -> WholeWordButton {
        var configuration = UIButton.Configuration.filled()
        configuration.title = title
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
        if symbolYields {
            configuration.image = UIImage(systemName: "shuffle", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14))
            configuration.imagePadding = 6
        }
        let button = WholeWordButton(configuration: configuration)
        button.titleFont = { .systemFont(ofSize: 15, weight: .semibold) }
        button.titleLines = lines
        button.symbolYields = symbolYields
        return button
    }

    @discardableResult
    @MainActor private func show(_ row: UIView, in window: UIWindow, width: CGFloat) -> NSLayoutConstraint {
        row.translatesAutoresizingMaskIntoConstraints = false
        window.addSubview(row)
        let widthOfTheRow = row.widthAnchor.constraint(equalToConstant: width)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: window.leadingAnchor),
            row.topAnchor.constraint(equalTo: window.topAnchor, constant: 80),
            widthOfTheRow,
        ])
        window.layoutIfNeeded()
        return widthOfTheRow
    }

    @MainActor private func drawnSize(of button: UIButton) throws -> CGFloat {
        let title = try XCTUnwrap(button.titleLabel?.attributedText)
        return try XCTUnwrap(title.attribute(.font, at: 0, effectiveRange: nil) as? UIFont).pointSize
    }

    @MainActor private func makeWindow() throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        return window
    }
}
