import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Stores covers that lie on this disk for albums that have none, a few at a time, and tells the screens as they come in. It
/// only ever fills a cover that was neither found nor chosen before.
nonisolated struct CoverAdoption: Sendable {

    /// A cover to look for: where under the library folder it may be, and the songs it is the cover of, one for each pair of
    /// names it is stored under.
    struct Cover: Sendable {
        let paths: [String]
        var songs: [FolderSong]
    }

    enum Reading: Sendable {
        case picture(Data)
        case nothing
        /// It is not all there yet and was written a moment ago.
        case arriving
    }

    private enum Answer: Sendable {
        case stored([HoistedAlbumCover])
        case nothing
        case arriving(Cover)
    }

    private static let perAnnouncement = 48
    private static let readers = 4

    let database: DatabaseManager
    /// Hears of the covers as they come in, once each album's credit was settled again: a compilation is shown under a credit
    /// of its own and takes its cover from the performers it was just stored under.
    let announce: @Sendable ([HoistedAlbumCover]) -> Void

    /// Stores what `read` finds for each of `covers`. Answers how many there were, and which are still being copied.
    func store(_ covers: [Cover], read: @escaping @Sendable (Cover) -> Reading) async -> (stored: Int, arriving: [Cover]) {
        guard !covers.isEmpty else { return (0, []) }
        var stored = 0
        var arriving: [Cover] = []
        var unannounced: [HoistedAlbumCover] = []
        await withTaskGroup(of: Answer.self) { group in
            var pending = covers.makeIterator()
            func addNext() {
                guard !Task.isCancelled, let cover = pending.next() else { return }
                group.addTask { answer(for: cover, read: read) }
            }
            for _ in 0..<Self.readers { addNext() }
            for await answer in group {
                switch answer {
                case .stored(let covers):
                    stored += 1
                    unannounced += covers
                case .arriving(let cover):
                    arriving.append(cover)
                case .nothing:
                    break
                }
                if unannounced.count >= Self.perAnnouncement {
                    settleAndAnnounce(unannounced)
                    unannounced.removeAll()
                }
                addNext()
            }
        }
        settleAndAnnounce(unannounced)
        return (stored, arriving)
    }

    private func answer(for cover: Cover, read: @Sendable (Cover) -> Reading) -> Answer {
        switch read(cover) {
        case .nothing: return .nothing
        case .arriving: return .arriving(cover)
        case .picture(let data):
            do {
                for song in cover.songs {
                    try database.saveAlbumCoverArtIfMissing(title: song.albumTitle, artist: song.artist, data: data)
                }
                return .stored(cover.songs.map { song in
                    HoistedAlbumCover(
                        albumTitle: song.albumTitle, artist: song.artist,
                        tileKey: HoistedAlbumCover.tileKey(albumTitle: song.albumTitle, credit: song.credit)
                    )
                })
            } catch {
                MidgarLog.error("Covers: one could not be stored: \(error.localizedDescription)", category: .database)
                return .nothing
            }
        }
    }

    private func settleAndAnnounce(_ covers: [HoistedAlbumCover]) {
        guard !covers.isEmpty else { return }
        do {
            try database.resolveAlbumCredits()
        } catch {
            MidgarLog.error("Covers: the album credits could not be settled: \(error.localizedDescription)", category: .database)
        }
        announce(covers)
    }
}
