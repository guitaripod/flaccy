import FlaccyCore
import Foundation

/// When the pictures beside the songs are looked through (`FolderCoverAdoption`).
extension Library {

    /// How many pictures are read before a library that changed is shown, so that music just added arrives with its covers.
    /// The first scan of a large library fills in the rest while the person is looking at it.
    nonisolated static let folderCoversBeforeListing = 48

    /// Reads the pictures in the background and only then lets the lookups online go on, which would otherwise fetch a cover
    /// for an album that has one on this disk. A picture still being copied is forgotten again, so the next look at the folder
    /// finds it new.
    func scheduleFolderCovers(_ pictures: [String: [String]]) {
        folderPictures = pictures
        folderCoverTask?.cancel()
        folderCoverTask = Task {
            let arriving = await adoptFolderCovers(pictures)
            guard !Task.isCancelled else { return }
            arriving.forEach { folderPictures[$0] = nil }
            await EnrichmentCoordinator.shared.resume()
        }
    }

    /// Fills missing covers from the first `limit` of `pictures` and tells the first scan's mosaic and every screen that shows
    /// a cover. Answers the folders whose picture was still being copied.
    @concurrent
    @discardableResult
    nonisolated func adoptFolderCovers(_ pictures: [String: [String]], atMost limit: Int = .max) async -> [String] {
        await FolderCoverAdoption(database: db, root: documentsDirectory) { covers in
            Library.announceHoisted(covers)
            AlbumArtworkCache.shared.invalidate(keys: covers.map { (title: $0.albumTitle, artist: $0.artist) })
        }.run(pictures, atMost: limit)
    }
}
