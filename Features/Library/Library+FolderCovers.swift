import FlaccyCore
import FlaccyEngine
import Foundation

/// When the covers that lie on this disk are looked for: beside the songs (`FolderCoverAdoption`) and, once, inside those an
/// earlier build read (`EmbeddedCoverAdoption`).
extension Library {

    /// How many pictures are read before a library that changed is shown, so that music just added arrives with its covers.
    /// The first scan of a large library fills in the rest while the person is looking at it.
    nonisolated static let folderCoversBeforeListing = 48

    private static let embeddedCoversKey = "flaccy.embeddedCoversAdopted"

    /// Reads the pictures in the background and only then lets the lookups online go on, which would otherwise fetch a cover
    /// for an album that has one on this disk. A picture still being copied is forgotten again, so the next look at the folder
    /// finds it new.
    func scheduleFolderCovers(_ pictures: [String: [String]]) {
        folderPictures = pictures
        folderCoverTask?.cancel()
        isReadingCovers = true
        folderCoverTask = Task {
            let arriving = await adoptFolderCovers(pictures)
            guard !Task.isCancelled else { return }
            arriving.forEach { folderPictures[$0] = nil }
            await adoptEmbeddedCoversOnce()
            guard !Task.isCancelled else { return }
            isReadingCovers = false
            await EnrichmentCoordinator.shared.resume()
        }
    }

    /// Fills missing covers from the first `limit` of `pictures` and tells the first scan's mosaic and every screen that shows
    /// a cover. Answers the folders whose picture was still being copied.
    @concurrent
    @discardableResult
    nonisolated func adoptFolderCovers(_ pictures: [String: [String]], atMost limit: Int = .max) async -> [String] {
        await FolderCoverAdoption(adoption: coverAdoption, root: documentsDirectory).run(pictures, atMost: limit)
    }

    /// Every song of an empty library is still to be read, with its picture.
    func noteEmbeddedCoversNeedNoLook() {
        UserDefaults.standard.set(true, forKey: Self.embeddedCoversKey)
    }

    private func adoptEmbeddedCoversOnce() async {
        guard !UserDefaults.standard.bool(forKey: Self.embeddedCoversKey) else { return }
        guard await adoptEmbeddedCovers(), !Task.isCancelled else { return }
        UserDefaults.standard.set(true, forKey: Self.embeddedCoversKey)
    }

    @concurrent
    nonisolated private func adoptEmbeddedCovers() async -> Bool {
        await EmbeddedCoverAdoption(adoption: coverAdoption, root: documentsDirectory).run()
    }

    nonisolated private var coverAdoption: CoverAdoption {
        CoverAdoption(database: db) { covers in
            Library.announceHoisted(covers)
            AlbumArtworkCache.shared.invalidate(keys: covers.map { (title: $0.albumTitle, artist: $0.artist) })
        }
    }
}
