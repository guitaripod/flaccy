import Foundation

nonisolated extension FileManager {

    /// Moves an item to the Trash, or removes it on an Apple TV, which has none.
    func discardItem(at url: URL) throws {
        #if os(tvOS)
        try removeItem(at: url)
        #else
        try trashItem(at: url, resultingItemURL: nil)
        #endif
    }
}
