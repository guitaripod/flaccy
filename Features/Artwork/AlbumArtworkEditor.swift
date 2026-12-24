import CoreGraphics
import MidgarCore
import FlaccyCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Saving and clearing a person-chosen cover. The cover is stored under every
/// key a surface can ask for the release by, because tracks look their art up
/// by their own album title and performing artist while album cards use the
/// grouped title and artist.
nonisolated enum AlbumArtworkEditor {

    static let outputPixelSize: CGFloat = 1600
    static let maximumSourcePixels: CGFloat = 3200
    /// The qualities a cover is saved at, the best first, until one fits the size Flaccy Server stores.
    private static let jpegQualities: [CGFloat] = [0.9, 0.8, 0.7, 0.55]
    private static let maximumJPEGBytes = 2 * 1024 * 1024

    static func keys(for album: Album) -> [(title: String, artist: String)] {
        var seen = Set<String>()
        var keys: [(title: String, artist: String)] = []
        let candidates = [(album.title, album.artist)] + album.tracks.map { ($0.albumTitle, $0.artist) }
        for (title, artist) in candidates where !title.isEmpty {
            guard seen.insert("\(title)\0\(artist)").inserted else { continue }
            keys.append((title, artist))
        }
        return keys
    }

    static func hasCustomCover(_ album: Album) -> Bool {
        DatabaseManager.shared.hasCustomCover(forKeys: keys(for: album))
    }

    static func hasCustomCover(_ subject: ArtworkSubject) -> Bool {
        switch subject.kind {
        case .album: hasCustomCover(subject.album)
        case .playlist(let id): DatabaseManager.shared.hasPlaylistCover(id: id)
        }
    }

    static func encode(_ image: PlatformImage) -> Data? {
        smallEnough { image.jpegData(compressionQuality: $0) }
    }

    /// Decodes picked or downloaded bytes at no more than the source ceiling,
    /// so a 12000-pixel scan never becomes a 500 MB bitmap.
    static func decodeSource(_ data: Data) -> CGImage? {
        AlbumArtworkCache.decode(data, maxPixelSize: maximumSourcePixels)?.cgImage
    }

    /// The square the person framed, resampled straight from the source with
    /// high-quality filtering and encoded as the JPEG the database stores. The
    /// side never exceeds what the source can supply for that framing.
    static func render(_ image: CGImage, framing: ArtworkFraming) -> Data? {
        let side = framing.outputPixels(limit: Int(outputPixelSize))
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.draw(image, in: drawRect(for: framing, side: Double(side)))
        guard let output = context.makeImage() else { return nil }
        return jpegData(from: output)
    }

    /// Where the whole source lands in the output square. Core Graphics counts
    /// y from the bottom while the framing counts it from the top, so the
    /// source's top edge sits `visibleY` scaled pixels above the output's.
    static func drawRect(for framing: ArtworkFraming, side: Double) -> CGRect {
        let scale = side / framing.visibleSide
        let width = framing.imageWidth * scale
        let height = framing.imageHeight * scale
        return CGRect(
            x: -framing.visibleX * scale,
            y: side + framing.visibleY * scale - height,
            width: width,
            height: height
        )
    }

    /// The first of the qualities whose JPEG a server would keep, or the smallest there is.
    private static func smallEnough(_ encoded: (CGFloat) -> Data?) -> Data? {
        var smallest: Data?
        for quality in jpegQualities {
            guard let data = encoded(quality) else { break }
            smallest = data
            if data.count <= maximumJPEGBytes { break }
        }
        return smallest
    }

    private static func jpegData(from image: CGImage) -> Data? {
        smallEnough { jpegData(from: image, quality: $0) }
    }

    private static func jpegData(from image: CGImage, quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: quality,
        ] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    static func save(_ data: Data, for subject: ArtworkSubject) throws {
        switch subject.kind {
        case .album:
            try save(data, for: subject.album)
        case .playlist(let id):
            try DatabaseManager.shared.savePlaylistCover(data, id: id)
            AlbumArtworkCache.shared.invalidate(keys: [(subject.cacheTitle, subject.cacheArtist)])
            MidgarLog.info("Custom cover saved for playlist \(subject.title) (\(data.count / 1024) KB)", category: .content)
        }
    }

    static func reset(_ subject: ArtworkSubject) throws {
        switch subject.kind {
        case .album:
            try reset(subject.album)
        case .playlist(let id):
            try DatabaseManager.shared.clearPlaylistCover(id: id)
            AlbumArtworkCache.shared.invalidate(keys: [(subject.cacheTitle, subject.cacheArtist)])
            MidgarLog.info("Custom cover cleared for playlist \(subject.title)", category: .content)
        }
    }

    static func save(_ data: Data, for album: Album) throws {
        let keys = keys(for: album)
        try DatabaseManager.shared.saveCustomCover(data, forKeys: keys)
        AlbumArtworkCache.shared.invalidate(keys: keys)
        MidgarLog.info("Custom cover saved for \(album.title) (\(data.count / 1024) KB)", category: .content)
    }

    static func reset(_ album: Album) throws {
        let keys = keys(for: album)
        try DatabaseManager.shared.clearCustomCover(forKeys: keys)
        AlbumArtworkCache.shared.invalidate(keys: keys)
        MidgarLog.info("Custom cover cleared for \(album.title)", category: .content)
    }
}

/// What the artwork editor is choosing a cover for: a release, or a playlist.
/// A playlist is addressed in the artwork cache by the reserved key
/// `PlaylistCover` defines, and carries a stand-in `Album` holding its tracks so
/// the folder and tag finders can read their files like a release's.
nonisolated struct ArtworkSubject: Sendable {

    enum Kind: Sendable {
        case album
        case playlist(id: Int64)
    }

    let kind: Kind
    let title: String
    let credit: String
    let album: Album

    init(album: Album) {
        kind = .album
        title = album.title
        credit = album.artist
        self.album = album
    }

    init(playlistId: Int64, name: String, tracks: [Track]) {
        kind = .playlist(id: playlistId)
        title = name
        credit = ""
        album = Album(title: name, artist: "", artwork: nil, tracks: tracks, year: nil, genre: nil)
    }

    var isPlaylist: Bool {
        if case .playlist = kind { return true }
        return false
    }

    var tracks: [Track] { album.tracks }

    var cacheTitle: String {
        if case .playlist(let id) = kind { return PlaylistCover.title(forPlaylist: id) }
        return title
    }

    var cacheArtist: String { isPlaylist ? PlaylistCover.artist : credit }

    /// The line under the sheet's title: the artist for a release, the track
    /// count for a playlist.
    var subtitle: String {
        isPlaylist ? String(localized: "Playlist · \(tracks.count) tracks").dotsKept : [title, credit].joinedByDots()
    }

    /// What the online search starts with. A playlist's name matches no
    /// catalog entry, so its search starts empty and waits for the person.
    var defaultQuery: String {
        isPlaylist ? "" : OnlineArtworkSearch.defaultQuery(title: title, artist: credit)
    }
}
