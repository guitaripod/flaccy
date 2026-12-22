import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Gives an album whose files carry no picture the one lying beside them, `cover.jpg` and its like, which many rippers and
/// stores write there and nowhere else. `FolderCovers` decides whose picture it is, and it only ever fills a cover that was
/// neither found nor chosen before.
nonisolated struct FolderCoverAdoption: Sendable {

    /// A picture under the library folder and the songs it is the cover of, one for each pair of names it is stored under.
    private struct Cover: Sendable {
        let path: String
        var songs: [FolderSong]
    }

    private enum Answer: Sendable {
        case stored([HoistedAlbumCover])
        case unusable
        /// It is not all there yet and was written a moment ago.
        case arriving(folder: String)
    }

    private static let perAnnouncement = 48
    private static let readers = 4
    /// A picture that is not whole counts as still being copied for this long after it was last written to.
    private static let settleInterval: TimeInterval = 30

    let database: DatabaseManager
    let root: URL
    /// Hears of the covers as they come in, once each album's credit was settled again: a compilation is shown under a credit
    /// of its own and takes its cover from the performers it was just stored under.
    let announce: @Sendable ([HoistedAlbumCover]) -> Void

    /// Stores a cover for each album of the library folder that has none and a picture beside its songs, the first `limit`
    /// pictures in the order of the songs' paths. Answers the folders whose picture was still being copied, which are worth
    /// another look.
    func run(_ pictures: [String: [String]], atMost limit: Int = .max) async -> [String] {
        let wanted = covers(among: pictures).prefix(limit)
        guard !wanted.isEmpty else { return [] }
        var read = 0
        var arriving: [String] = []
        var unannounced: [HoistedAlbumCover] = []
        await withTaskGroup(of: Answer.self) { group in
            var pending = wanted.makeIterator()
            func addNext() {
                guard !Task.isCancelled, let cover = pending.next() else { return }
                group.addTask { store(cover) }
            }
            for _ in 0..<Self.readers { addNext() }
            for await answer in group {
                switch answer {
                case .stored(let covers):
                    read += 1
                    unannounced += covers
                case .arriving(let folder):
                    arriving.append(folder)
                case .unusable:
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
        MidgarLog.info("Covers: \(read) of \(wanted.count) pictures beside the songs became covers", category: .content)
        return arriving
    }

    /// The pictures to read. With a cover for every album this costs one look at the database, and without a picture in the
    /// folder not even that.
    private func covers(among pictures: [String: [String]]) -> [Cover] {
        guard !pictures.isEmpty else { return [] }
        do {
            let bare = try database.fetchFolderSongsWithoutCover().filter { song in
                FolderCovers.places(forSongAt: song.path).contains { pictures[$0] != nil }
            }
            guard !bare.isEmpty else { return [] }
            let songs = try database.fetchFolderAlbumTitles().map { (path: $0.path, release: Self.releaseKey($0.albumTitle)) }
            return Self.covers(of: bare, in: FolderCovers(names: pictures, songs: songs))
        } catch {
            MidgarLog.error("Covers beside the songs could not be matched: \(error.localizedDescription)", category: .database)
            return []
        }
    }

    private static func covers(of songs: [FolderSong], in folders: FolderCovers) -> [Cover] {
        var covers: [Cover] = []
        var places: [String: Int] = [:]
        var settled = Set<String>()
        for song in songs {
            let names = "\(song.albumTitle)\0\(song.artist)"
            guard !settled.contains(names),
                  let path = folders.picture(forSongAt: song.path, of: releaseKey(song.albumTitle)) else { continue }
            settled.insert(names)
            if let place = places[path] {
                covers[place].songs.append(song)
            } else {
                places[path] = covers.count
                covers.append(Cover(path: path, songs: [song]))
            }
        }
        return covers
    }

    /// The release a title names, as album credits are settled by, or the title itself when nothing in it is a letter or digit.
    private static func releaseKey(_ albumTitle: String) -> String {
        let key = LibraryHygiene.normalize(LibraryHygiene.releaseTitle(albumTitle))
        return key.isEmpty ? albumTitle : key
    }

    private func store(_ cover: Cover) -> Answer {
        let file = root.appendingPathComponent(cover.path, isDirectory: false)
        let facts = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        guard let size = facts?.fileSize, size <= ArtworkLocalRules.maximumFileBytes,
              let picture = try? Data(contentsOf: file), ArtworkLocalRules.isWhole(picture),
              let data = MetadataService.storedCover(from: picture)
        else {
            let isArriving = facts?.contentModificationDate.map { abs($0.timeIntervalSinceNow) < Self.settleInterval } ?? false
            MidgarLog.notice("Covers: \(cover.path) \(isArriving ? "is not all there yet" : "could not be used")", category: .content)
            return isArriving ? .arriving(folder: (cover.path as NSString).deletingLastPathComponent) : .unusable
        }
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
            MidgarLog.error("Covers: \(cover.path) could not be stored: \(error.localizedDescription)", category: .database)
            return .unusable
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
