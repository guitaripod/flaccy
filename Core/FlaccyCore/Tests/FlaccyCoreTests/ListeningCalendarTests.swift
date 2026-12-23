import Foundation
import XCTest
@testable import FlaccyCore

final class ListeningCalendarTests: XCTestCase {

    private func phone(_ identifier: Calendar.Identifier, _ locale: String, zone: String = "UTC") throws -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.locale = Locale(identifier: locale)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
        return calendar
    }

    func testYearsAreCountedInTheCalendarThePhoneIsSetTo() throws {
        let phones: [(Calendar.Identifier, String)] = [
            (.gregorian, "en_US"), (.buddhist, "th_TH"), (.islamicUmmAlQura, "ar_SA"), (.persian, "fa_IR"),
            (.hebrew, "he_IL"), (.republicOfChina, "zh_TW"), (.indian, "hi_IN"), (.iso8601, "de_DE"),
        ]
        for (identifier, locale) in phones {
            XCTAssertEqual(Calendar.listening(on: try phone(identifier, locale)).identifier, identifier, locale)
        }
    }

    func testAYearIsFoundAgainByItsNumberInEveryCalendarAPhoneCanBeSetTo() throws {
        let days = stride(from: 1_009_843_200.0, to: 1_900_000_000, by: 86_400 * 97).map(Date.init(timeIntervalSince1970:))
        let identifiers: [Calendar.Identifier] = [
            .gregorian, .buddhist, .chinese, .coptic, .ethiopicAmeteMihret, .ethiopicAmeteAlem, .hebrew, .iso8601, .indian,
            .islamic, .islamicCivil, .islamicTabular, .islamicUmmAlQura, .japanese, .persian, .republicOfChina,
        ]
        for identifier in identifiers {
            let calendar = Calendar.listening(on: try phone(identifier, "en_US"))
            for day in days {
                let year = calendar.component(.year, from: day)
                let start = try XCTUnwrap(calendar.date(from: DateComponents(year: year)), "\(identifier) \(year)")
                XCTAssertEqual(calendar.dateInterval(of: .year, for: day)?.start, start, "\(identifier) \(day)")
            }
        }
    }

    func testEveryMonthOfAYearHasAPlaceInItsChart() throws {
        let identifiers: [Calendar.Identifier] = [.gregorian, .buddhist, .islamicUmmAlQura, .hebrew, .persian, .coptic, .ethiopicAmeteMihret]
        for identifier in identifiers {
            let calendar = try phone(identifier, "en_US")
            let months = stride(from: 1_009_843_200.0, to: 1_900_000_000, by: 86_400 * 9).map {
                calendar.component(.month, from: Date(timeIntervalSince1970: $0))
            }
            XCTAssertEqual(months.max(), calendar.mostMonthsInAYear, "\(identifier)")
            XCTAssertGreaterThanOrEqual(calendar.veryShortStandaloneMonthSymbols.count, calendar.mostMonthsInAYear, "\(identifier)")
        }
        XCTAssertEqual(try phone(.gregorian, "en_US").mostMonthsInAYear, 12)
        XCTAssertEqual(try phone(.hebrew, "he_IL").mostMonthsInAYear, 13)
    }

    func testACalendarWhoseYearsStartOverGivesWayToTheGregorianOne() throws {
        var japanese = try phone(.japanese, "ja_JP", zone: "Asia/Tokyo")
        japanese.firstWeekday = 2
        japanese.minimumDaysInFirstWeek = 4
        let listening = Calendar.listening(on: japanese)
        XCTAssertEqual(listening.identifier, .gregorian)
        XCTAssertEqual(listening.locale, japanese.locale)
        XCTAssertEqual(listening.timeZone, japanese.timeZone)
        XCTAssertEqual(listening.firstWeekday, 2)
        XCTAssertEqual(listening.minimumDaysInFirstWeek, 4)
    }
}
