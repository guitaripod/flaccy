import FlaccyCore
import FlaccyEngine
import Foundation

/// When this disk is asked for what an album lacks, before anyone is asked online: for a cover beside the songs
/// (`FolderCoverAdoption`) and, once, inside those an earlier build read (`EmbeddedCoverAdoption`), and for the year and the
/// genres in the tags of songs that were read before Flaccy kept them (`SongDetailsPass`).
extension Library {

    /// How many pictures are read before a library that changed is shown, so that music just added arrives with its covers.
    /// The first scan of a large library fills in the rest while the person is looking at it.
    nonisolated static let folderCoversBeforeListing = 48

    private static let embeddedCoversKey = "flaccy.embeddedCoversAdopted"

    /// Reads the pictures and the tags in the background and only then lets the lookups online go on, which would otherwise fetch
    /// what an album has on this disk, or ask about half an album while the rest of it is being copied in. A picture still being
    /// copied is forgotten again, so the next look at the folder finds it new.
    func scheduleFolderCovers(_ pictures: [String: [String]], isFolderRead: Bool = true) {
        self.isFolderRead = isFolderRead
        folderPictures = pictures
        let earlier = folderCoverTask
        earlier?.cancel()
        isReadingCovers = true
        folderCoverTask = Task {
            await earlier?.value
            guard !Task.isCancelled else { return }
            let arriving = await adoptFolderCovers(pictures)
            guard !Task.isCancelled else { return }
            arriving.forEach { folderPictures[$0] = nil }
            await adoptEmbeddedCoversOnce()
            guard !Task.isCancelled else { return }
            isReadingCovers = false
            await askKnownSongsForDetails()
            guard !Task.isCancelled, !isReceivingSongs else { return }
            await EnrichmentCoordinator.shared.resume()
        }
    }

    /// Waits until this disk has been asked, so that nobody is asked online about what a file here says. False while the library
    /// folder is out of reach and holds songs that were never asked; the scan that finds it again starts the lookups.
    func settleDiskReading() async -> Bool {
        var settled: Task<Void, Never>?
        while let task = folderCoverTask, task != settled {
            await task.value
            settled = task
        }
        if isFolderRead { return true }
        return await !hasUnaskedSongs()
    }

    @concurrent
    nonisolated private func hasUnaskedSongs() async -> Bool {
        (try? db.hasUnaskedSongs()) ?? true
    }

    private func askKnownSongsForDetails() async {
        let learnt = await SongDetailsPass(database: db, root: documentsDirectory).run()
        if learnt > 0 { await reloadFromDatabase() }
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
        guard isFolderRead, !UserDefaults.standard.bool(forKey: Self.embeddedCoversKey) else { return }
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
