import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Gives an album whose files carry no picture the one lying beside them, `cover.jpg` and its like, which many rippers and
/// stores write there and nowhere else. `FolderCovers` decides whose picture it is.
nonisolated struct FolderCoverAdoption: Sendable {

    /// A picture that is not whole counts as still being copied for this long after it was last written to.
    private static let settleInterval: TimeInterval = 30

    let adoption: CoverAdoption
    let root: URL

    /// Stores a cover for each album of the library folder that has none and a picture beside its songs, the first `limit`
    /// pictures in the order of the songs' paths. Answers the folders whose picture was still being copied, which are worth
    /// another look.
    func run(_ pictures: [String: [String]], atMost limit: Int = .max) async -> [String] {
        let wanted = Array(covers(among: pictures).prefix(limit))
        guard !wanted.isEmpty else { return [] }
        let result = await adoption.store(wanted) { read($0.paths[0]) }
        MidgarLog.info("Covers: \(result.stored) of \(wanted.count) pictures beside the songs became covers", category: .content)
        return result.arriving.map { ($0.paths[0] as NSString).deletingLastPathComponent }
    }

    /// The pictures to read. With a cover for every album this costs one look at the database, and without a picture in the
    /// folder not even that.
    private func covers(among pictures: [String: [String]]) -> [CoverAdoption.Cover] {
        guard !pictures.isEmpty else { return [] }
        do {
            let bare = try adoption.database.fetchFolderSongsWithoutCover().filter { song in
                FolderCovers.places(forSongAt: song.path).contains { pictures[$0] != nil }
            }
            guard !bare.isEmpty else { return [] }
            let songs = try adoption.database.fetchFolderAlbumTitles().map { (path: $0.path, release: Self.releaseKey($0.albumTitle)) }
            return Self.covers(of: bare, in: FolderCovers(names: pictures, songs: songs))
        } catch {
            MidgarLog.error("Covers beside the songs could not be matched: \(error.localizedDescription)", category: .database)
            return []
        }
    }

    private static func covers(of songs: [FolderSong], in folders: FolderCovers) -> [CoverAdoption.Cover] {
        var covers: [CoverAdoption.Cover] = []
        var places: [String: Int] = [:]
        var settled = Set<String>()
        for song in songs {
            guard !settled.contains(song.names),
                  let path = folders.picture(forSongAt: song.path, of: releaseKey(song.albumTitle)) else { continue }
            settled.insert(song.names)
            if let place = places[path] {
                covers[place].songs.append(song)
            } else {
                places[path] = covers.count
                covers.append(CoverAdoption.Cover(paths: [path], songs: [song]))
            }
        }
        return covers
    }

    /// The release a title names, as album credits are settled by, or the title itself when nothing in it is a letter or digit.
    private static func releaseKey(_ albumTitle: String) -> String {
        let key = LibraryHygiene.normalize(LibraryHygiene.releaseTitle(albumTitle))
        return key.isEmpty ? albumTitle : key
    }

    private func read(_ path: String) -> CoverAdoption.Reading {
        let file = root.appendingPathComponent(path, isDirectory: false)
        let facts = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        if let size = facts?.fileSize, size <= ArtworkLocalRules.maximumFileBytes,
           let picture = try? Data(contentsOf: file), ArtworkLocalRules.isWhole(picture),
           let data = MetadataService.storedCover(from: picture) { return .picture(data) }
        let isArriving = facts?.contentModificationDate.map { abs($0.timeIntervalSinceNow) < Self.settleInterval } ?? false
        MidgarLog.notice("Covers: \(path) \(isArriving ? "is not all there yet" : "could not be used")", category: .content)
        return isArriving ? .arriving : .nothing
    }
}
