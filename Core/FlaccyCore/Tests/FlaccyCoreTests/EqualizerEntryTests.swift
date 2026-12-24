import XCTest

@testable import FlaccyCore

final class EqualizerEntryTests: XCTestCase {

    func testReadsWhatAFieldShowsAndWhatPeopleType() {
        XCTAssertEqual(EqualizerEntry.number("+3.0 dB"), 3)
        XCTAssertEqual(EqualizerEntry.number("\u{2212}2,4 dB"), -2.4)
        XCTAssertEqual(EqualizerEntry.number("-2.4"), -2.4)
        XCTAssertEqual(EqualizerEntry.number("- 2.4"), -2.4)
        XCTAssertEqual(EqualizerEntry.number(" 0,71 "), 0.71)
        XCTAssertEqual(EqualizerEntry.number(".5"), 0.5)
        XCTAssertEqual(EqualizerEntry.number("-.5"), -0.5)
        XCTAssertEqual(EqualizerEntry.number("0.125"), 0.125)
        XCTAssertEqual(EqualizerEntry.number("3."), 3)
        XCTAssertNil(EqualizerEntry.number("dB"))
        XCTAssertNil(EqualizerEntry.number(""))
    }

    func testReadsAFrequencyWithItsUnit() {
        XCTAssertEqual(EqualizerEntry.frequency("90"), 90)
        XCTAssertEqual(EqualizerEntry.frequency("90 Hz"), 90)
        XCTAssertEqual(EqualizerEntry.frequency("31.25"), 31.25)
        XCTAssertEqual(EqualizerEntry.frequency("2.5k"), 2_500)
        XCTAssertEqual(EqualizerEntry.frequency("2,5 kHz"), 2_500)
        XCTAssertEqual(EqualizerEntry.frequency("1.125 kHz"), 1_125)
        XCTAssertEqual(EqualizerEntry.frequency("12KHZ"), 12_000)
        XCTAssertNil(EqualizerEntry.frequency("kHz"))
    }

    func testReadsGroupedThousands() {
        XCTAssertEqual(EqualizerEntry.frequency("1,250"), 1_250)
        XCTAssertEqual(EqualizerEntry.frequency("12.500 Hz"), 12_500)
        XCTAssertEqual(EqualizerEntry.frequency("1 250 Hz"), 1_250)
        XCTAssertEqual(EqualizerEntry.frequency("1\u{202F}250"), 1_250)
        XCTAssertEqual(EqualizerEntry.frequency("20,000"), 20_000)
    }

    func testReadsTheDigitsAndUnitsOfOtherLanguages() {
        XCTAssertEqual(EqualizerEntry.frequency("95 \u{0413}\u{0446}"), 95)
        XCTAssertEqual(EqualizerEntry.frequency("2,5 \u{043A}\u{0413}\u{0446}"), 2_500)
        XCTAssertEqual(EqualizerEntry.frequency("\u{0662}\u{066B}\u{0665} kHz"), 2_500)
        XCTAssertEqual(EqualizerEntry.frequency("\u{0661}\u{066C}\u{0662}\u{0665}\u{0660} Hz"), 1_250)
        XCTAssertEqual(EqualizerEntry.number("\u{2212}\u{061C}\u{0663}\u{066B}\u{0660} dB"), -3)
        XCTAssertEqual(EqualizerEntry.number("\u{061C}-\u{0663}\u{066B}\u{0665}"), -3.5)
    }
}
