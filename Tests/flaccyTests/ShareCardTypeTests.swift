import UIKit
import XCTest
@testable import flaccy

/// The captions of the share cards fit in every language, and a card is turned over for one that is read from the right.
nonisolated final class ShareCardTypeTests: XCTestCase {

    private static let page = StoryFormat.story.canvasSize.width - StoryCardRenderer.margin * 2

    func testAShortCaptionKeepsItsFullTypeOnOneLine() {
        let type = SpacedType.fitting(["TOP ARTISTS", "TOP TRACKS"], in: 141, look: .caption)
        XCTAssertEqual(type.font.pointSize, 12)
        XCTAssertEqual(type.lines, 1)
        XCTAssertEqual(type.spacing(of: "TOP"), 2.2)
    }

    func testACaptionTooLongForItsRoomTakesTwoWholeLines() {
        let captions = ["SUOSITUIMMAT ARTISTIT", "SUOSITUIMMAT KAPPALEET"]
        let type = SpacedType.fitting(captions, in: 141, look: .caption)
        XCTAssertEqual(type.lines, 2)
        XCTAssertTrue(captions.allSatisfy { type.lineCount(of: $0, in: 141) == 2 })
        XCTAssertGreaterThan(type.font.pointSize, 10)
    }

    func testJoinedLettersAreNotPulledApart() {
        let type = SpacedType.fitting(["RECAP"], in: 200, look: .chrome)
        XCTAssertEqual(type.spacing(of: "ملخص"), 0)
        XCTAssertEqual(type.spacing(of: "สรุป"), 0)
        XCTAssertEqual(type.spacing(of: "まとめ"), 3)
    }

    /// A line picked because it fits must not come out wider on the card and lose its last letters.
    func testTypeWithoutSpacingIsAsWideAsItWasMeasured() {
        let font = UIFont.systemFont(ofSize: 13, weight: .bold)
        for line in ["التشغيلات: ١١ · ٢٨٪ من الإجمالي", "11 Wiedergaben · 28 % aller Wiedergaben", "AVATAR To Ty. Wave"] {
            let plain = (line as NSString).size(withAttributes: [.font: font]).width
            let asSet = (line as NSString).size(withAttributes: SpacedType.attributes(font, kern: 0)).width
            XCTAssertEqual(asSet, plain, accuracy: 0.01)
        }
    }

    func testEveryCaptionFitsItsRoomInEveryLanguage() throws {
        for language in Bundle.main.localizations where language != "Base" {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let words = try XCTUnwrap(Bundle(path: path))
            func fits(_ keys: [String], in width: CGFloat, _ look: SpacedType.Look, line: UInt = #line) {
                let texts = keys.map { words.localizedString(forKey: $0, value: nil, table: nil) }
                XCTAssertEqual(cut(texts, in: width, look), [], "\(language)", line: line)
            }
            fits(["TOP ARTISTS", "TOP TRACKS"], in: (Self.page - 18) / 2, .caption)
            fits(["TOP ARTIST", "TOP TRACK"], in: Self.page - 148 - 18, .caption)
            fits(["MINUTES LISTENED"], in: Self.page - 104 - 16, .caption)
            for key in ["MY TOP ARTISTS", "MY TOP ALBUMS", "MY TOP TRACKS", "MY RECAP", "MY YEAR IN MUSIC", "THE NUMBERS", "MONTH BY MONTH"] {
                fits([key], in: Self.page, .caption)
            }
            for key in ["MINUTES LISTENED", "TRACKS PLAYED", "ARTISTS", "DAY STREAK"] { fits([key], in: Self.page - 110, .tableCaption) }
            for key in ["DAYS OF MUSIC", "DIFFERENT TRACKS", "TRACKS PLAYED", "ARTISTS", "ALBUMS"] {
                fits([key], in: (Self.page - 16) / 2, .gridCaption)
            }
            for key in ["RECAP", "YEAR IN MUSIC"] { fits([key], in: Self.page - 22, .chrome) }
            XCTAssertEqual(cut([span(in: language)], in: Self.page - 22, .chrome), [], "\(language)")
        }
    }

    @MainActor
    func testACardIsTurnedOverForALanguageReadFromTheRight() throws {
        let theme = try XCTUnwrap(StoryTheme.all(for: YearInMusicCardTests.sampleData(), artwork: .empty).first)
        let size = CGSize(width: 200, height: 60)
        for isRightToLeft in [false, true] {
            var end: CGFloat = 0
            let image = try XCTUnwrap(StoryCanvas.image(size: size, scale: 1, theme: theme, isRightToLeft: isRightToLeft) { canvas in
                XCTAssertEqual(
                    canvas.placed(CGRect(x: 10, y: 5, width: 40, height: 20)).minX, isRightToLeft ? 150 : 10
                )
                end = canvas.text("Corvid", font: .systemFont(ofSize: 20, weight: .bold), color: .white, at: 10, x: 30, maxWidth: 150)
            })
            XCTAssertGreaterThan(end, 30)
            let ink = try XCTUnwrap(inkedColumns(of: image))
            XCTAssertEqual(isRightToLeft ? size.width - CGFloat(ink.upperBound) : CGFloat(ink.lowerBound), 30, accuracy: 4)
        }
    }

    /// The captions that would be cut in the type they get, or break a word.
    private func cut(_ texts: [String], in width: CGFloat, _ look: SpacedType.Look) -> [String] {
        let type = SpacedType.fitting(texts, in: width, look: look)
        return texts.filter { type.lineCount(of: $0, in: width) > type.lines }
    }

    /// The days a card of twelve months covers, as its footer says them in `language`.
    private func span(in language: String) -> String {
        let formatter = DateIntervalFormatter()
        formatter.locale = Locale(identifier: language)
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        let end = Date(timeIntervalSince1970: 1_798_000_000)
        return formatter.string(from: end.addingTimeInterval(-365 * 86_400), to: end).uppercased(with: formatter.locale)
    }

    /// The first and last column of a black picture that holds something bright.
    private func inkedColumns(of image: UIImage) -> ClosedRange<Int>? {
        guard let picture = image.cgImage else { return nil }
        let width = picture.width, height = picture.height
        var pixels = [UInt8](repeating: 0, count: width * height)
        let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        )
        context?.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        let columns = (0..<width).filter { x in (0..<height).contains { pixels[$0 * width + x] > 200 } }
        guard let first = columns.first, let last = columns.last else { return nil }
        return first...last
    }
}
