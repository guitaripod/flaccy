import Foundation
import MidgarCore

/// The folder a security-scoped bookmark leads to, found reachable, with the sandbox's permit for it open until `release`.
/// Finding it can take minutes: a network drive's computer may be asleep, away or silent, and macOS may ask for a login.
nonisolated struct BookmarkedFolder: Sendable {

    /// What may be done about a network drive that is not connected.
    enum Reach {
        case onlyConnected
        /// Connects it with the login macOS has saved.
        case connecting
        /// Lets macOS ask for the login as well, when the drive's computer answers and wants one.
        case askingToLogIn
    }

    let url: URL
    /// The bookmark to keep in place of the one that led here, which is out of date.
    let refreshedBookmark: Data?
    private let permitted: URL?

    init?(_ bookmark: Data, reach: Reach) {
        guard let (folder, isStale) = Self.resolve(bookmark, reach: reach) else { return nil }
        let permitted = folder.startAccessingSecurityScopedResource() ? folder : nil
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            MidgarLog.notice("Bookmarked library folder unreachable at \(folder.path)", category: .content)
            permitted?.stopAccessingSecurityScopedResource()
            return nil
        }
        url = folder.standardizedFileURL
        refreshedBookmark = isStale ? try? folder.bookmarkData(
            options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil
        ) : nil
        self.permitted = permitted
    }

    func release() {
        permitted?.stopAccessingSecurityScopedResource()
    }

    private static func resolve(_ bookmark: Data, reach: Reach) -> (folder: URL, isStale: Bool)? {
        do {
            do {
                return try resolve(bookmark, with: reach == .onlyConnected ? .withoutMounting : .withoutUI)
            } catch let error as POSIXError where reach == .askingToLogIn && [.EAUTH, .ENEEDAUTH, .EACCES].contains(error.code) {
                return try resolve(bookmark, with: [])
            }
        } catch {
            let cause = error as NSError
            MidgarLog.notice("Library bookmark leads nowhere now (\(cause.domain) \(cause.code))", category: .content)
            return nil
        }
    }

    private static func resolve(_ bookmark: Data, with options: URL.BookmarkResolutionOptions) throws -> (folder: URL, isStale: Bool) {
        var isStale = false
        let folder = try URL(
            resolvingBookmarkData: bookmark, options: options.union(.withSecurityScope), relativeTo: nil, bookmarkDataIsStale: &isStale
        )
        return (folder, isStale)
    }
}
