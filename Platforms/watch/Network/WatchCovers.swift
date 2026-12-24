import FlaccyCore
import Foundation

/// The covers of the albums Discover shows on the watch, which has none of them in its library: the one thing it asks the
/// network for itself. They come from Apple, and only those of the albums the phone last sent are kept.
actor WatchCovers {

    static let shared = WatchCovers()

    /// How many pixels wide a cover is asked for.
    enum Size: Int {
        case row = 200
        case page = 400
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    private let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "DiscoverCovers", directoryHint: .isDirectory)
    private var asked: [URL: Task<Data?, Never>] = [:]

    /// The cover `art` as it came, `nil` when there is none or it cannot be had now.
    func cover(_ art: String, _ size: Size) async -> Data? {
        guard let address = Discover.cover(art, pixels: size.rawValue) else { return nil }
        let file = folder.appending(path: "\(Discover.coverName(art)) \(size.rawValue).jpg", directoryHint: .notDirectory)
        if let kept = try? Data(contentsOf: file) { return kept }
        let task = asked[address] ?? Task { await Self.fetch(address) }
        asked[address] = task
        let fresh = await task.value
        asked[address] = nil
        if let fresh {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? fresh.write(to: file, options: .atomic)
        }
        return fresh
    }

    /// Lets go of every cover but those of `arts`.
    func keep(only arts: [String]) {
        let names = Set(arts.map(Discover.coverName))
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            let name = file.lastPathComponent.split(separator: " ").dropLast().joined(separator: " ")
            if !names.contains(name) { try? FileManager.default.removeItem(at: file) }
        }
    }

    private static func fetch(_ address: URL) async -> Data? {
        guard let (data, response) = try? await session.data(from: standIn.map { $0.appending(path: address.path()) } ?? address),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// Where the drawn covers of the demo's invented catalogue come from, in a debug launch with `FLACCY_DISCOVER_COVERS`.
    private static var standIn: URL? {
        #if DEBUG
        ProcessInfo.processInfo.environment["FLACCY_DISCOVER_COVERS"].flatMap(URL.init(string:))
        #else
        nil
        #endif
    }
}
