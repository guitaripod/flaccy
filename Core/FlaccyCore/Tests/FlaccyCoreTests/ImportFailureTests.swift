import Foundation
import XCTest
@testable import FlaccyCore

/// The Rust half (`linux/shared/src/import_failure.rs`) pins the same answers for the errors both systems have.
final class ImportFailureTests: XCTestCase {

    private func error(_ domain: String, _ code: Int, under cause: NSError? = nil, says text: String = "It broke.") -> NSError {
        var info: [String: Any] = [NSLocalizedDescriptionKey: text]
        info[NSUnderlyingErrorKey] = cause
        return NSError(domain: domain, code: code, userInfo: info)
    }

    func testAFullDiskIsNamedHoweverDeepItLies() {
        let full = error(NSPOSIXErrorDomain, Int(ENOSPC))
        XCTAssertEqual(ImportFailure(full), .noSpace)
        XCTAssertEqual(ImportFailure(error(NSPOSIXErrorDomain, Int(EDQUOT))), .noSpace)
        XCTAssertEqual(ImportFailure(error(NSCocoaErrorDomain, 640)), .noSpace)
        XCTAssertEqual(ImportFailure(error(NSCocoaErrorDomain, 512, under: error("Vendor", 1, under: full))), .noSpace)
    }

    func testAPlaceThatWentAwayIsUnreachable() {
        for code in [ENOENT, EIO, ENODEV, ETIMEDOUT, ENOTCONN, EHOSTDOWN, ENETUNREACH, ESTALE] {
            let copyFailed = error(NSCocoaErrorDomain, 256, under: error(NSPOSIXErrorDomain, Int(code)))
            XCTAssertEqual(ImportFailure(copyFailed), .unreachable, "\(code)")
        }
        XCTAssertEqual(ImportFailure(error(NSCocoaErrorDomain, 260)), .unreachable)
        XCTAssertEqual(ImportFailure(error(NSCocoaErrorDomain, 4353)), .unreachable)
        XCTAssertEqual(ImportFailure(error(NSCocoaErrorDomain, 4355)), .unreachable)
        XCTAssertEqual(ImportFailure(error("NSFileProviderErrorDomain", -1004)), .unreachable)
        XCTAssertEqual(ImportFailure(error(NSURLErrorDomain, NSURLErrorNotConnectedToInternet)), .unreachable)
    }

    func testAnythingElseKeepsTheSystemsWords() {
        let locked = error(NSCocoaErrorDomain, 257, under: error(NSPOSIXErrorDomain, Int(EACCES)), says: "No permission.")
        XCTAssertEqual(ImportFailure(locked), .other("No permission."))
        let signedOut = error("NSFileProviderErrorDomain", -1000, says: "Sign in first.")
        XCTAssertEqual(ImportFailure(signedOut), .other("Sign in first."))
    }

    func testOneCauseStandsForSeveral() {
        XCTAssertEqual(ImportFailure.unreachable.outweighing(nil), .unreachable)
        XCTAssertEqual(ImportFailure.noSpace.outweighing(.unreachable), .noSpace)
        XCTAssertEqual(ImportFailure.unreachable.outweighing(.noSpace), .noSpace)
        XCTAssertEqual(ImportFailure.other("B").outweighing(.unreachable), .unreachable)
        XCTAssertEqual(ImportFailure.other("B").outweighing(.other("A")), .other("A"))
    }

    /// The error a real copy gives, so the rule rests on what the system does and not only on codes typed here.
    func testARealCopyOfAFileThatIsGoneIsUnreachable() {
        let gone = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertThrowsError(try FileManager.default.copyItem(at: gone, to: gone.appendingPathExtension("part"))) {
            XCTAssertEqual(ImportFailure($0), .unreachable)
        }
    }
}
