import CoreGraphics
import FlaccyCore
import FlaccyEngine
import Foundation
import ImageIO
import MidgarCore

/// The covers the paywall's hero is built from: the listener's own most played albums, the most played in front,
/// each with the plays counted for it, so the screen that asks for Lifetime is made of their music and says so. Albums without a play counted yet follow in the
/// library's order, and without any art the hero keeps its plain look. The free sample album never stands in for
/// their music.
nonisolated enum PaywallCover {

    /// A decoded cover and whose it is. `CGImage` is immutable once made, so handing it between the database
    /// read and the main thread shares nothing that can change.
    struct Art: @unchecked Sendable {
        let image: CGImage
        let albumTitle: String
        let artist: String
        /// How many plays of the album Flaccy has counted. None for an album that is here only for its cover.
        let playCount: Int

        /// What tells this album from another: a palette's cache key and a card's id.
        var key: String { "paywall\u{0}\(albumTitle)\u{0}\(artist)" }
    }

    private struct Candidate: Sendable {
        let title: String
        let artist: String
        var playCount = 0
    }

    /// The longest edge the cover is decoded at: sharp on a 3x screen at the size the header shows it.
    static let edge = 720

    /// How many albums are tried for art before giving up, most played first.
    private static let triesForArt = 12

    /// How many covers the hero hangs. Its hand shows five at once and moves through them all.
    static let handSize = 8

    @MainActor
    static func loadHand(from library: LibraryProviding = Library.shared) async -> [Art] {
        let sampleNames = SampleMusicService.sampleFileNames
        var sampleKeys = Set<String>()
        var fallbacks: [Candidate] = []
        for album in library.albums {
            if let first = album.tracks.first, SampleMusicService.isSample(first.fileURL, among: sampleNames) {
                sampleKeys.insert(key(album.title, album.artist))
            } else if fallbacks.count < triesForArt, !album.title.isEmpty {
                fallbacks.append(Candidate(title: album.title, artist: album.artist))
            }
        }
        let hand = await read(excluding: sampleKeys, fallbacks: fallbacks)
        let front = hand.first.map { "\($0.albumTitle) by \($0.artist)" } ?? "none"
        MidgarLog.info("Paywall hero covers: \(hand.count), in front \(front)", category: .purchases)
        return hand
    }

    @concurrent
    private static func read(excluding sampleKeys: Set<String>, fallbacks: [Candidate]) async -> [Art] {
        let database = DatabaseManager.shared
        let played = (try? database.lastPlayedByAlbum()) ?? []
        let ranked = played
            .filter { $0.playCount > 0 && !$0.albumTitle.isEmpty && !sampleKeys.contains(key($0.albumTitle, $0.artist)) }
            .sorted { lhs, rhs in
                lhs.playCount != rhs.playCount ? lhs.playCount > rhs.playCount : lhs.lastPlayed > rhs.lastPlayed
            }
            .prefix(triesForArt)
            .map { Candidate(title: $0.albumTitle, artist: $0.artist, playCount: $0.playCount) }
        var hand: [Art] = []
        var seen = Set<String>()
        for candidate in ranked + fallbacks where hand.count < handSize {
            guard seen.insert(key(candidate.title, candidate.artist)).inserted,
                  let data = try? database.fetchAlbumArtwork(title: candidate.title, artist: candidate.artist),
                  let image = squareImage(from: data)
            else { continue }
            hand.append(Art(image: image, albumTitle: candidate.title, artist: candidate.artist, playCount: candidate.playCount))
        }
        return hand
    }

    private static func key(_ title: String, _ artist: String) -> String {
        title.lowercased() + "\u{0}" + artist.lowercased()
    }

    /// Decodes the art no larger than `edge` and redraws its centred square, since covers are not always square,
    /// as plain sRGB RGBA. A decoder hands back whatever byte layout the file had, and a layout that skips its
    /// first byte reaches Metal with its channels shifted, which lit a teal cover magenta.
    static func squareImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: edge,
              ] as CFDictionary)
        else { return nil }
        let side = min(decoded.width, decoded.height)
        guard side >= 16,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        context.interpolationQuality = .high
        let origin = CGPoint(x: -CGFloat(decoded.width - side) / 2, y: -CGFloat(decoded.height - side) / 2)
        context.draw(decoded, in: CGRect(origin: origin, size: CGSize(width: decoded.width, height: decoded.height)))
        return context.makeImage()
    }
}
