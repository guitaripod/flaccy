import MidgarCommerce
import UIKit
import XCTest
@testable import flaccy

/// A plan's name is never broken by what stands beside it: its badge goes below it as soon as a long price or a long
/// language leaves the two no room in one line.
nonisolated final class PlanPickerViewTests: XCTestCase {

    @MainActor func testTheBadgeStandsBesideTheNameWhereBothFit() throws {
        let (name, badge) = try lifetimeCard(price: "$34.99", width: 420)
        XCTAssertEqual(name.midY, badge.midY, accuracy: 1)
        XCTAssertGreaterThanOrEqual(badge.minX, name.maxX)
    }

    @MainActor func testTheBadgeGoesBelowANameThatNeedsTheLine() throws {
        let (name, badge) = try lifetimeCard(price: "Rp 699.000.000.000", width: 327)
        XCTAssertGreaterThanOrEqual(badge.minY, name.maxY)
        XCTAssertEqual(badge.minX, name.minX, accuracy: 0.5)
    }

    @MainActor func testTheNameKeepsItsWordsAndItsSizeAtTheNarrowestWidth() throws {
        let picker = picker(price: "$34.99", width: 272)
        let name = try XCTUnwrap(picker.first(WholeWordLabel.self))
        let text = try XCTUnwrap(name.attributedText)
        XCTAssertGreaterThanOrEqual(name.bounds.width, WholeWords.widestPiece(of: text))
        XCTAssertGreaterThanOrEqual(name.bounds.height, name.font.lineHeight.rounded(.down))
    }

    /// The frames of the lifetime plan's name and badge, both in the row they share.
    @MainActor private func lifetimeCard(price: String, width: CGFloat) throws -> (name: CGRect, badge: CGRect) {
        let picker = picker(price: price, width: width)
        let badge = try XCTUnwrap(picker.first(PlanBadgeView.self))
        let name = try XCTUnwrap(badge.superview?.first(WholeWordLabel.self))
        return (name.frame, badge.frame)
    }

    @MainActor private func picker(price: String, width: CGFloat) -> PlanPickerView {
        let product = StoreProduct(id: "lifetime", displayName: "Lifetime", description: "", displayPrice: price)
        let picker = PlanPickerView()
        picker.configure(offers: [PurchaseOffer(plan: .lifetime, storeProduct: product)], welcomeBackEnds: nil)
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
}

@MainActor private extension UIView {
    /// The first view of a class in the order they are drawn.
    func first<View: UIView>(_ kind: View.Type) -> View? {
        if let view = self as? View { return view }
        return subviews.lazy.compactMap { $0.first(kind) }.first
    }
}
