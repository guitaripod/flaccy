import FlaccyCore
import Foundation
import MidgarCore

/// Discover's files as this device holds them, so its pages open before the network answers and without one. Each is kept
/// as it came, behind a line with the tag it is asked for again by. `DiskCaches` bounds the folder.
actor DiscoverFiles {

    static let shared = DiscoverFiles()

    private struct Kept {
        let tag: String
        let body: Data
    }

    private let client: DiscoverClient
    private let folder: URL

    init(client: DiscoverClient = DiscoverClient(), folder: URL = DiskCaches.discover.url) {
        self.client = client
        self.folder = folder
    }

    /// What is kept of `file`, asking nobody.
    func kept(_ file: DiscoverClient.File) -> Data? {
        read(file)?.body
    }

    /// Asks whether there is a newer `file` and keeps it: `nil` when what is kept still stands or there is none.
    func renewed(_ file: DiscoverClient.File) async throws(DiscoverClient.Failure) -> Data? {
        switch try await client.read(file, tag: read(file)?.tag) {
        case .unchanged, .missing: return nil
        case .changed(let body, let tag):
            keep(Kept(tag: tag, body: body), as: file)
            return body
        }
    }

    /// Lets go of a file that turned out not to be readable, so the next question fetches it whole.
    func forget(_ file: DiscoverClient.File) {
        try? FileManager.default.removeItem(at: url(of: file))
    }

    private func read(_ file: DiscoverClient.File) -> Kept? {
        let url = url(of: file)
        guard let whole = try? Data(contentsOf: url, options: .mappedIfSafe), let end = whole.firstIndex(of: UInt8(ascii: "\n")) else { return nil }
        CacheFolder.markUsed(url)
        return Kept(tag: String(decoding: whole[..<end], as: UTF8.self), body: whole[whole.index(after: end)...])
    }

    private func keep(_ kept: Kept, as file: DiscoverClient.File) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try (Data("\(kept.tag)\n".utf8) + kept.body).write(to: url(of: file), options: .atomic)
        } catch {
            MidgarLog.error("Discover could not keep \(file.path): \(error.localizedDescription)", category: .content)
        }
    }

    private func url(of file: DiscoverClient.File) -> URL {
        folder.appending(path: file.path.replacingOccurrences(of: "/", with: "-"), directoryHint: .notDirectory)
    }
}
