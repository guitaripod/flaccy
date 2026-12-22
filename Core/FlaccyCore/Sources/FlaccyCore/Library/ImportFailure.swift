import Foundation

/// Why songs of an import could not be copied, told apart only where the person's next step differs. Mirrored in Rust as
/// `linux/shared/src/import_failure.rs`.
public enum ImportFailure: Sendable, Equatable {

    /// The disk the library lies on filled up.
    case noSpace
    /// The place the songs are in stopped handing them over: a cloud folder, a network share or a drive that went away.
    case unreachable
    /// Anything else, in the system's own words.
    case other(String)

    /// Reads the error and what it says lies under it, since a copy fails with a general error wrapped around the one
    /// that tells why.
    public init(_ error: any Error) {
        let causes = Self.chain(from: error as NSError)
        if causes.contains(where: Self.saysNoSpace) {
            self = .noSpace
        } else if causes.contains(where: Self.saysUnreachable) {
            self = .unreachable
        } else {
            self = .other(error.localizedDescription)
        }
    }

    /// The one cause an import tells when songs failed for several: a full disk first, then a place out of reach, then
    /// whatever came first.
    public func outweighing(_ earlier: ImportFailure?) -> ImportFailure {
        guard let earlier, earlier.weight >= weight else { return self }
        return earlier
    }

    private var weight: Int {
        switch self {
        case .noSpace: 2
        case .unreachable: 1
        case .other: 0
        }
    }

    private static let deepestCause = 8

    private static func chain(from error: NSError) -> [NSError] {
        var causes: [NSError] = []
        var next: NSError? = error
        while let cause = next, causes.count < deepestCause {
            causes.append(cause)
            next = cause.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return causes
    }

    private static func saysNoSpace(_ error: NSError) -> Bool {
        switch error.domain {
        case NSCocoaErrorDomain: error.code == CocoaError.fileWriteOutOfSpace.rawValue
        case NSPOSIXErrorDomain: [ENOSPC, EDQUOT].contains(Int32(clamping: error.code))
        default: false
        }
    }

    private static func saysUnreachable(_ error: NSError) -> Bool {
        switch error.domain {
        case NSURLErrorDomain: true
        case NSCocoaErrorDomain: unreachableCocoaCodes.contains(error.code)
        case NSPOSIXErrorDomain: unreachablePOSIXCodes.contains(Int32(clamping: error.code))
        case fileProviderDomain: unreachableFileProviderCodes.contains(error.code)
        default: false
        }
    }

    private static let unreachableCocoaCodes: Set<Int> = [
        CocoaError.fileNoSuchFile.rawValue,
        CocoaError.fileReadNoSuchFile.rawValue,
        CocoaError.ubiquitousFileUnavailable.rawValue,
        CocoaError.ubiquitousFileUbiquityServerNotAvailable.rawValue,
    ]

    private static let unreachablePOSIXCodes: Set<Int32> = [
        ENOENT, EIO, ENXIO, ENODEV, ENETDOWN, ENETUNREACH, ENETRESET, ECONNABORTED, ECONNRESET, ENOTCONN, ETIMEDOUT,
        ECONNREFUSED, EHOSTDOWN, EHOSTUNREACH, ESTALE,
    ]

    /// File Provider's own errors, by name since only an app that hosts one links the framework: the server is out of
    /// reach, the item is gone from it, and the item could not be brought in step.
    private static let fileProviderDomain = "NSFileProviderErrorDomain"
    private static let unreachableFileProviderCodes: Set<Int> = [-1004, -1005, -2005]
}
