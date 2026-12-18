import FlaccyCore
import XCTest
@testable import flaccy

/// CarPlay caps a list's rows and sections; however big the library, every album and artist stays one or two taps
/// away, filed under the letters the phone's index uses.
nonisolated final class CarPlayShelfTests: XCTestCase {

    private let collation = LibraryCollation(locale: Locale(identifier: "en_US"))

    private func plan(_ names: [String], maxItems: Int, maxSections: Int) -> CarPlayShelf<String> {
        let sorted = collation.sorted(names) { [$0] }
        return CarPlayShelf.plan(sorted, name: { $0 }, collation: collation, maxItems: maxItems, maxSections: maxSections)
    }

    func testAListThatFitsIsOnePageOfLetteredSections() {
        let shelf = plan(["Beta", "alpha", "Ångström", "Charlie", "2112"], maxItems: 100, maxSections: 50)
        guard case .sections(let runs) = shelf else { return XCTFail("expected sections, got \(shelf)") }
        XCTAssertEqual(runs.map(\.letter), ["#", "A", "B", "C"])
        XCTAssertEqual(runs.map(\.elements), [["2112"], ["alpha", "Ångström"], ["Beta"], ["Charlie"]])
    }

    func testTooManyRowsBecomesAPageOfLetters() {
        let names = (0..<30).map { "A\($0)" } + (0..<5).map { "B\($0)" }
        let shelf = plan(names, maxItems: 20, maxSections: 50)
        guard case .letters(let runs) = shelf else { return XCTFail("expected letters, got \(shelf)") }
        XCTAssertEqual(runs.map(\.letter), ["A", "A", "B"])
        XCTAssertEqual(runs.map(\.elements.count), [20, 10, 5])
        XCTAssertEqual(runs[0].title, "\(runs[0].elements.first!) – \(runs[0].elements.last!)")
        XCTAssertEqual(runs[2].title, "B")
        XCTAssertEqual(Set(runs.flatMap(\.elements)), Set(names), "every name stays reachable")
        XCTAssertTrue(runs.allSatisfy { $0.elements.count <= 20 })
    }

    func testTooManySectionsBecomesAPageOfLetters() {
        let shelf = plan(["Alpha", "Beta", "Charlie", "Delta"], maxItems: 100, maxSections: 3)
        guard case .letters(let runs) = shelf else { return XCTFail("expected letters, got \(shelf)") }
        XCTAssertEqual(runs.map(\.title), ["A", "B", "C", "D"])
    }

    func testAnEmptyLibraryHasNoSections() {
        guard case .sections(let runs) = plan([], maxItems: 10, maxSections: 10) else { return XCTFail("expected sections") }
        XCTAssertTrue(runs.isEmpty)
    }

    func testAHugeLibraryKeepsEveryRowWithinTheCap() {
        let names = (0..<50_000).map { String(format: "%c%05d", 65 + $0 % 26, $0) }
        let shelf = plan(names, maxItems: 500, maxSections: 50)
        guard case .letters(let runs) = shelf else { return XCTFail("expected letters") }
        XCTAssertLessThanOrEqual(runs.count, 500)
        XCTAssertTrue(runs.allSatisfy { $0.elements.count <= 500 })
        XCTAssertEqual(runs.reduce(0) { $0 + $1.elements.count }, names.count)
    }
}
