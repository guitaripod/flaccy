import FlaccyCore
import Foundation
import GRDB

/// What keeps the library from being opened. The library itself stays as it was, and the cause goes away by the person's
/// hand, by itself or with an update.
public enum LibraryObstacle: Equatable, Sendable {

    /// The device has no room for the little that opening the library writes.
    case noSpace

    /// Anything else, in a few words that stand inside a sentence.
    case other(String)

    /// Under this much free space SQLite cannot be sure of a journal beside the library.
    static let leastSpace: Int64 = 8 * 1024 * 1024

    /// Tells a full device from everything else, by what SQLite or the system answered or by the space that is left, which
    /// says nothing about a file that the system keeps from the app (`isHeldBack`).
    public init(_ error: any Error, isHeldBack: Bool = false, freeSpace: Int64?) {
        let isFull = (error as? DatabaseError)?.resultCode == .SQLITE_FULL || (error as? CocoaError)?.code == .fileWriteOutOfSpace
        if isFull || !isHeldBack && freeSpace.map({ $0 < Self.leastSpace }) == true {
            self = .noSpace
        } else if let error = error as? DatabaseError {
            self = .other("SQLite \(error.extendedResultCode.rawValue)")
        } else {
            self = .other(error.localizedDescription.withoutFullStop)
        }
    }
}
