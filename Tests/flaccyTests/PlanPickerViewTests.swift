import MidgarCommerce
import UIKit
import XCTest
@testable import flaccy

/// A plan's name is never broken by what stands beside it: its badge goes below it as soon as a long price or a long
/// language leaves the two no room in one line.
nonisolated final class PlanPickerViewTests: XCTestCase {

    @MainActor func testTheBadgeStandsBesideTheNameWhereBothFit() throws {
        let (name, badge) = try lifetimeCard(price: "$44.99", width: 420)
        XCTAssertEqual(name.midY, badge.midY, accuracy: 1)
        XCTAssertGreaterThanOrEqual(badge.minX, name.maxX)
    }

    @MainActor func testTheBadgeGoesBelowANameThatNeedsTheLine() throws {
        let (name, badge) = try lifetimeCard(price: "Rp 699.000.000.000", width: 327)
        XCTAssertGreaterThanOrEqual(badge.minY, name.maxY)
        XCTAssertEqual(badge.minX, name.minX, accuracy: 0.5)
    }

    @MainActor func testTheNameKeepsItsWordsAndItsSizeAtTheNarrowestWidth() throws {
        let picker = picker(price: "$44.99", width: 272)
        let name = try XCTUnwrap(picker.first(WholeWordLabel.self))
        let text = try XCTUnwrap(name.attributedText)
        XCTAssertGreaterThanOrEqual(name.bounds.width, WholeWords.widestPiece(of: text))
        XCTAssertGreaterThanOrEqual(name.bounds.height, name.font.lineHeight.rounded(.down))
    }

    /// The paywall may be open while the reader changes the text size. The price moves under the name for the large ones
    /// and has to come all the way back.
    @MainActor func testACardIsLaidOutAsBeforeOnceTheTextSizeIsBack() throws {
        let picker = picker(price: "$44.99", width: 327)
        let window = try XCTUnwrap(picker.window)
        window.isHidden = false
        window.layoutIfNeeded()
        let before = picker.frames()
        window.show(at: .accessibilityLarge)
        XCTAssertNotEqual(picker.frames(), before)
        window.show(at: .large)
        XCTAssertEqual(picker.frames(), before)
    }

    @MainActor func testAMonthlyPayerHasNoRowForTheMonthTheyAlreadyPay() {
        let picker = picker(price: "$44.99", width: 420)
        XCTAssertEqual(picker.rowsShown, 2)
        picker.configure(offers: [offer(.lifetime, "$44.99"), offer(.yearly, "$24.99"), offer(.monthly, "$5.99")], welcomeBackEnds: nil)
        XCTAssertEqual(picker.rowsShown, 3)
        picker.configure(offers: [], welcomeBackEnds: nil)
        XCTAssertEqual(picker.rowsShown, 3, "the rows keep their places while the prices load")
    }

    /// The frames of the lifetime plan's name and badge, both in the row they share.
    @MainActor private func lifetimeCard(price: String, width: CGFloat) throws -> (name: CGRect, badge: CGRect) {
        let picker = picker(price: price, width: width)
        let badge = try XCTUnwrap(picker.first(PlanBadgeView.self))
        let name = try XCTUnwrap(badge.superview?.first(WholeWordLabel.self))
        return (name.frame, badge.frame)
    }

    @MainActor private func picker(price: String, width: CGFloat) -> PlanPickerView {
        let picker = PlanPickerView()
        picker.configure(offers: [offer(.lifetime, price)], welcomeBackEnds: nil)
        picker.translatesAutoresizingMaskIntoConstraints = false
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 800))
        window.addSubview(picker)
        NSLayoutConstraint.activate([
            picker.topAnchor.constraint(equalTo: window.topAnchor),
            picker.widthAnchor.constraint(equalToConstant: width),
        ])
        window.layoutIfNeeded()
        return picker
    }

    @MainActor private func offer(_ plan: PurchasePlan, _ price: String) -> PurchaseOffer {
        PurchaseOffer(plan: plan, storeProduct: StoreProduct(id: plan.rawValue, displayName: "", description: "", displayPrice: price))
    }
}

@MainActor private extension PlanPickerView {
    var rowsShown: Int { subviews.first?.subviews.filter { !$0.isHidden }.count ?? 0 }
}

@MainActor private extension UIView {
    /// The first view of a class in the order they are drawn.
    func first<View: UIView>(_ kind: View.Type) -> View? {
        if let view = self as? View { return view }
        return subviews.lazy.compactMap { $0.first(kind) }.first
    }

    /// Every view that shows in it with its class and its frame, in the order they are drawn.
    func frames() -> [String] {
        isHidden ? [] : ["\(type(of: self)) \(frame.integral)"] + subviews.flatMap { $0.frames() }
    }
}

@MainActor private extension UIWindow {
    /// Gives the window another text size and time to hand it on to everything in it.
    func show(at size: UIContentSizeCategory) {
        traitOverrides.preferredContentSizeCategory = size
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        layoutIfNeeded()
    }
}
