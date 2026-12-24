import UIKit
import XCTest
@testable import flaccy

nonisolated final class FittingSegmentedControlTests: XCTestCase {

    @MainActor
    func testTheLibrarysTabsAreWholeInEveryLanguageOnEveryPhone() throws {
        try checkTheLibrarysTabs(in: "Flaccy's own look")
    }

    @MainActor
    func testTheLibrarysTabsAreWholeInTheLettersOfEveryTheme() throws {
        XCTAssertGreaterThan(themesToWear.count, 3)
        for theme in themesToWear {
            try wearing(theme) { try checkTheLibrarysTabs(in: theme) }
        }
    }

    @MainActor
    func testTheTitlesAreFittedAgainWhenTheThemeChanges() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        defer { window.isHidden = true }
        let control = shown(["Albums", "Songs", "Artists", "Genres", "Playlists"], width: 343, font: .systemFont(ofSize: 13, weight: .semibold))
        window.addSubview(try XCTUnwrap(control.superview))
        window.layoutIfNeeded()
        let own = sizes(of: control)
        wearing("phosphor") {
            window.layoutIfNeeded()
            XCTAssertNotEqual(sizes(of: control), own)
            XCTAssertEqual(cutTitles(of: control), [])
        }
        window.layoutIfNeeded()
        XCTAssertEqual(sizes(of: control), own)
        XCTAssertEqual(cutTitles(of: control), [])
    }

    @MainActor
    private func checkTheLibrarysTabs(in look: String) throws {
        let languages = Bundle.main.localizations.filter { $0 != "Base" }
        XCTAssertGreaterThan(languages.count, 20)
        for language in languages {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let words = try XCTUnwrap(Bundle(path: path))
            let titles = ["Albums", "Songs", "Artists", "Genres", "Playlists"].map {
                words.localizedString(forKey: $0, value: nil, table: nil)
            }
            for width in [288.0, 343, 361, 398, 700] {
                let control = shown(titles, width: width, font: .systemFont(ofSize: 13, weight: .semibold))
                XCTAssertEqual(cutTitles(of: control), [], "\(language) at \(width) in \(look)")
            }
        }
    }

    @MainActor
    func testSegmentsAreEqualWhileEveryTitleFitsItsShare() {
        let roomy = shown(["Corvid", "Crane"], width: 343)
        XCTAssertEqual((0..<2).map(roomy.widthForSegment), [0, 0])
        XCTAssertEqual(sizes(of: roomy), [13])

        let uneven = shown(["Ola", "Meridian Wolde and the Long Way Home"], width: 343)
        XCTAssertGreaterThan(uneven.widthForSegment(at: 1), uneven.widthForSegment(at: 0) * 2)
        XCTAssertEqual(sizes(of: uneven), [13])
        XCTAssertEqual(cutTitles(of: uneven), [])
    }

    @MainActor
    func testAControlThatWasSqueezedGrowsBackToItsFullSize() {
        let control = shown(["Meridian Wolde", "Corvid & Crane", "Vera Holt"], width: 600)
        let asked = control.intrinsicContentSize
        control.frame.size.width = 250
        control.superview?.layoutIfNeeded()
        XCTAssertLessThan(sizes(of: control).max() ?? 0, 13)
        XCTAssertEqual(cutTitles(of: control), [])
        XCTAssertEqual(control.intrinsicContentSize, asked)

        control.frame.size.width = 600
        control.superview?.layoutIfNeeded()
        XCTAssertEqual(sizes(of: control), [13])
        XCTAssertEqual((0..<3).map(control.widthForSegment), [0, 0, 0])
        XCTAssertEqual(control.intrinsicContentSize, asked)
    }

    @MainActor
    func testLargeTextStaysInsideTheControl() {
        let control = shown(["Simple", "Advanced"], width: 343, font: .systemFont(ofSize: 44, weight: .semibold))
        XCTAssertEqual(cutTitles(of: control), [])
        XCTAssertTrue(labels(in: control).allSatisfy { $0.font.lineHeight <= control.bounds.height })
        XCTAssertGreaterThan(sizes(of: control).min() ?? 0, 18)
    }

    @MainActor
    private func shown(_ titles: [String], width: CGFloat, font: UIFont? = nil) -> UISegmentedControl {
        let control = FittingSegmentedControl(items: titles)
        control.selectedSegmentIndex = 0
        if let font {
            for state: UIControl.State in [.normal, .selected] { control.setTitleTextAttributes([.font: font], for: state) }
        }
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 800, height: 100))
        control.frame = CGRect(x: 0, y: 0, width: width, height: 32)
        host.addSubview(control)
        host.layoutIfNeeded()
        addTeardownBlock { _ = host }
        return control
    }

    @MainActor
    private func cutTitles(of control: UIView) -> [String] {
        labels(in: control).filter { label in
            label.bounds.width < label.sizeThatFits(CGSize(width: 9_999, height: 99)).width - 0.5
        }.map { $0.text ?? "" }
    }

    @MainActor
    private func sizes(of control: UIView) -> Set<CGFloat> {
        Set(labels(in: control).map { ($0.font.pointSize * 10).rounded() / 10 })
    }

    @MainActor
    private func labels(in view: UIView) -> [UILabel] {
        view.subviews.flatMap { view in (view as? UILabel).map { [$0] } ?? labels(in: view) }
    }
}
