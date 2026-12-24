import FlaccyCore
import UIKit
import XCTest
@testable import flaccy

/// A button filled with a theme's accent carries a title that reads on it, whatever state the button starts in.
nonisolated final class ThemedButtonTests: XCTestCase {

    @MainActor
    func testAFilledButtonsTitleReadsOnEveryThemesAccent() throws {
        for pack in themesToWear {
            try wearing(pack) {
                let button = UIButton(configuration: Self.filled)
                try show(button) { XCTAssertEqual(try title(of: button), onAccent(for: button), pack) }
            }
        }
    }

    @MainActor
    func testAButtonSwitchedOnAfterItWasShownReadsToo() throws {
        for pack in themesToWear {
            try wearing(pack) {
                let button = UIButton(configuration: Self.filled)
                button.isEnabled = false
                try show(button) {
                    button.isEnabled = true
                    settle(button)
                    XCTAssertEqual(try title(of: button), onAccent(for: button), pack)
                }
            }
        }
    }

    @MainActor
    func testAButtonGivenAnotherLookOnScreenReadsToo() throws {
        for pack in themesToWear {
            try wearing(pack) {
                let button = UIButton(configuration: .gray())
                try show(button) {
                    button.configuration = Self.filled
                    settle(button)
                    XCTAssertEqual(try title(of: button), onAccent(for: button), pack)
                    let page = button.superview
                    button.removeFromSuperview()
                    button.configuration = Self.filled
                    page?.addSubview(button)
                    settle(button)
                    XCTAssertEqual(try title(of: button), onAccent(for: button), "\(pack): given while off the screen")
                    button.configuration?.baseBackgroundColor = .systemRed
                    settle(button)
                    XCTAssertNil(button.configuration?.baseForegroundColor, "\(pack): the system picks what reads on a fill of the app's own")
                }
            }
        }
    }

    @MainActor
    func testTakingTheThemeOffGivesTheTitleItsWhiteBack() throws {
        try wearing("gallery") {
            let button = UIButton(configuration: Self.filled)
            try show(button) {
                XCTAssertEqual(try title(of: button), onAccent(for: button))
                AppTheme.shared.edit(animated: false) { $0.wear(pack: ThemeLibrary.defaultID) }
                button.window.map(AppTheme.shared.dress)
                settle(button)
                XCTAssertNil(button.configuration?.baseForegroundColor)
                XCTAssertEqual(try title(of: button), [255, 255, 255, 255])
            }
        }
    }

    @MainActor
    func testAButtonSwitchedOffStaysFaint() throws {
        let plain = UIButton(configuration: Self.filled)
        plain.isEnabled = false
        var faint: [CGFloat] = []
        try show(plain) { faint = [try alpha(ofTitleOn: plain)] }
        for pack in themesToWear {
            try wearing(pack) {
                let button = UIButton(configuration: Self.filled)
                button.isEnabled = false
                try show(button) { faint.append(try alpha(ofTitleOn: button)) }
            }
        }
        XCTAssertTrue(faint.allSatisfy { $0 < 0.6 }, "\(faint)")
    }

    @MainActor
    func testAButtonWithAColorOfItsOwnKeepsIt() throws {
        try wearing("phosphor") {
            var red = Self.filled
            red.baseBackgroundColor = .systemRed
            let button = UIButton(configuration: red)
            try show(button) { XCTAssertNil(button.configuration?.baseForegroundColor) }
            var white = Self.filled
            white.baseForegroundColor = .white
            let own = UIButton(configuration: white)
            try show(own) { XCTAssertEqual(own.configuration?.baseForegroundColor, .white) }
        }
    }

    @MainActor
    private static var filled: UIButton.Configuration {
        var configuration = UIButton.Configuration.filled()
        configuration.title = "Start Listening"
        return configuration
    }

    @MainActor
    private func show(_ button: UIButton, _ body: () throws -> Void) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        AppTheme.shared.dress(window)
        defer { window.isHidden = true }
        let page = UIViewController()
        button.frame = CGRect(x: 20, y: 100, width: 300, height: 50)
        page.view.addSubview(button)
        window.rootViewController = page
        window.isHidden = false
        window.layoutIfNeeded()
        try body()
    }

    /// Lets a button take the look it was just given.
    @MainActor
    private func settle(_ button: UIButton) {
        button.setNeedsLayout()
        button.superview?.layoutIfNeeded()
    }

    @MainActor
    private func onAccent(for button: UIButton) -> [Int] {
        paint(.flaccyOnAccent, in: button).map { Int(($0 * 255).rounded()) }
    }

    @MainActor
    private func title(of button: UIButton) throws -> [Int] {
        paint(try titleColor(of: button), in: button).map { Int(($0 * 255).rounded()) }
    }

    @MainActor
    private func alpha(ofTitleOn button: UIButton) throws -> CGFloat {
        paint(try titleColor(of: button), in: button)[3]
    }

    /// The color a button's title is drawn in: its text's own where it has one, else its label's.
    @MainActor
    private func titleColor(of button: UIButton) throws -> UIColor {
        let label = try XCTUnwrap(button.titleLabel)
        let text = try XCTUnwrap(label.attributedText)
        return text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor ?? label.textColor
    }

    @MainActor
    private func paint(_ color: UIColor, in view: UIView) -> [CGFloat] {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.resolvedColor(with: view.traitCollection).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue, alpha]
    }
}
