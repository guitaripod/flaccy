import Foundation

/// A file read a piece at a time. The last piece is kept, so walking through a song's headers asks a network share once.
final class SongBytes {

    private static let pieceLength = 64 * 1024

    private let handle: FileHandle
    private var piece: [UInt8] = []
    private var pieceStart = 0

    init?(_ url: URL) {
        guard url.isFileURL, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        self.handle = handle
    }

    deinit {
        try? handle.close()
    }

    /// `count` bytes from `offset` on, or nil when the file ends before them or they are more than a picture could need.
    func bytes(at offset: Int, count: Int) -> [UInt8]? {
        guard count <= ArtworkLocalRules.maximumFileBytes else { return nil }
        if offset < pieceStart || offset + count > pieceStart + piece.count {
            guard (try? handle.seek(toOffset: UInt64(offset))) != nil,
                  let read = try? handle.read(upToCount: max(count, Self.pieceLength)) else { return nil }
            piece = [UInt8](read)
            pieceStart = offset
        }
        let start = offset - pieceStart
        guard start + count <= piece.count else { return nil }
        return Array(piece[start..<(start + count)])
    }
}
