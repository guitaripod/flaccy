import FlaccyCore
import Foundation

/// One album's cover for one view, right for as long as the view shows that album.
///
/// `follow` answers with a cover that is decoded already. Everything later goes to `receive`: the cover once it is read, nil
/// when the album has none, and a new answer when one is found for it or another takes its place.
@MainActor
final class CoverFeed {

    /// Whether the followed album's cover is still being read, rather than known to be missing.
    private(set) var isReading = false

    private let cache: AlbumArtworkCache
    private let receive: @MainActor (PlatformImage?) -> Void
    private var album: (title: String, artist: String)?
    private var cover: PlatformImage?
    private var request = 0
    private var observer: ArtworkChangeObserver?

    init(from cache: AlbumArtworkCache = .shared, _ receive: @escaping @MainActor (PlatformImage?) -> Void) {
        self.cache = cache
        self.receive = receive
    }

    /// Following the album it follows already costs nothing, so a row can be drawn again without its cover blinking.
    func follow(title: String, artist: String) -> PlatformImage? {
        if let album, album == (title, artist) { return cover }
        if observer == nil {
            observer = ArtworkChangeObserver { [weak self] in self?.coverChanged($0) }
        }
        request += 1
        album = (title, artist)
        cover = cache.thumbnail(forAlbum: title, artist: artist)
        isReading = cover == nil
        if isReading { read(title: title, artist: artist) }
        return cover
    }

    /// Follows nothing, so nothing more is received.
    func stop() {
        request += 1
        album = nil
        cover = nil
        isReading = false
    }

    private func coverChanged(_ change: CoverChange) {
        guard let album, change.concerns(album.title) else { return }
        request += 1
        read(title: album.title, artist: album.artist)
    }

    private func read(title: String, artist: String) {
        let current = request
        cache.loadThumbnail(forAlbum: title, artist: artist) { [weak self] image in
            guard let self, request == current else { return }
            cover = image
            isReading = false
            receive(image)
        }
    }
}
