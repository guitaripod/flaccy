import FlaccyCore
import Foundation

/// An artist's photo from the memory or disk cache, else from
/// `ArtistPhotoLookup`, once for everybody who asks for it at the same time. The
/// iPhone, the iPad and the Mac show the same photos.
final class ArtistImageService {

    static let shared = ArtistImageService()

    private var inFlight: [String: Task<PlatformImage?, Never>] = [:]

    private init() {}

    func image(for artist: String) async -> PlatformImage? {
        let trimmed = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let key = Self.cacheKey(for: trimmed)

        if let cached = await ImageCache.shared.loadImage(forKey: key) {
            return cached
        }
        if let existing = inFlight[key] {
            return await existing.value
        }

        let task = Task { await ArtistPhotoLookup().photo(of: trimmed) }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil

        if let image {
            ImageCache.shared.store(image, forKey: key)
        }
        return image
    }

    /// Lets go of the picture kept for `artist`, whose photo is another one now.
    nonisolated static func forgetPhoto(of artist: String) {
        ImageCache.shared.remove(forKey: cacheKey(for: artist))
    }

    /// What an artist's picture is kept under. The Mac's changed when it began
    /// to share this service, because the ones it had kept were the first
    /// answer to a looser search.
    nonisolated static func cacheKey(for artist: String) -> String {
        #if os(macOS)
        let kind = "artist-portrait"
        #else
        let kind = "artist-photo"
        #endif
        return "\(kind)|\(artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }
}
