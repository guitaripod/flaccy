import FlaccyCore
import FlaccyEngine
import Foundation
import MidgarCore

/// Gives the albums of a library that was read by an earlier build the cover inside their own FLAC and Ogg files. That build saw
/// only a picture marked as the front cover (`EmbeddedPicture`). A song read from now on brings its picture along.
nonisolated struct EmbeddedCoverAdoption: Sendable {

    let adoption: CoverAdoption
    let root: URL
    var records = ScanJournal.home

    /// Asks the songs of every album without a cover for theirs, except those that once stopped the app. False when the library
    /// could not be read, which is worth another try.
    func run() async -> Bool {
        let songs: [FolderSong]
        do {
            songs = try adoption.database.fetchFolderSongsWithoutCover()
        } catch {
            MidgarLog.error("Covers inside the songs could not be looked for: \(error.localizedDescription)", category: .database)
            return false
        }
        let quarantined = ScanJournal.quarantinedPaths(in: records)
        let wanted = Self.covers(of: songs.filter { !quarantined.contains($0.path) })
        guard !wanted.isEmpty else { return true }
        let result = await adoption.store(wanted, read: read)
        MidgarLog.info("Covers: \(result.stored) of \(wanted.count) albums had one inside their songs", category: .content)
        return true
    }

    private static func covers(of songs: [FolderSong]) -> [CoverAdoption.Cover] {
        let readable = songs.filter { EmbeddedPicture.fileExtensions.contains(($0.path as NSString).pathExtension.lowercased()) }
        return Dictionary(grouping: readable, by: \.names).values
            .map { CoverAdoption.Cover(paths: $0.map(\.path), songs: [$0[0]]) }
            .sorted { $0.paths[0] < $1.paths[0] }
    }

    @Sendable
    private func read(_ cover: CoverAdoption.Cover) -> CoverAdoption.Reading {
        for path in cover.paths where !Task.isCancelled {
            guard let picture = EmbeddedPicture.cover(in: root.appendingPathComponent(path, isDirectory: false)),
                  let data = MetadataService.storedCover(from: picture) else { continue }
            return .picture(data)
        }
        return .nothing
    }
}

nonisolated extension FolderSong {

    /// The album title and performer a cover is stored under, as one word.
    var names: String { "\(albumTitle)\0\(artist)" }
}
