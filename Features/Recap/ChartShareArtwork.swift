import FlaccyEngine
import Foundation
import MidgarCore

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The covers one period's chart cards are drawn with, one per entry of each top list, resolved once per period and
/// shared by every card, format and theme drawn from it. Pictures never change once resolved, so they can be handed
/// to the thread that draws.
nonisolated struct ChartShareArtwork: @unchecked Sendable {
    let artists: [PlatformImage?]
    let albums: [PlatformImage?]
    let tracks: [PlatformImage?]

    static let empty = ChartShareArtwork(artists: [], albums: [], tracks: [])

    /// The picture every card is washed in: the period's top album cover, else its top artist's.
    var backdrop: PlatformImage? {
        albums.lazy.compactMap { $0 }.first ?? artists.lazy.compactMap { $0 }.first ?? tracks.lazy.compactMap { $0 }.first
    }

    func images(for kind: ChartShareKind) -> [PlatformImage?] {
        switch kind {
        case .artists, .overview: artists
        case .albums, .collage: albums
        case .tracks: tracks
        }
    }

    /// The Year in Music shape of the same covers, for the drawing helpers both card families share.
    var storyArtwork: StoryArtwork {
        StoryArtwork(collage: Array(albums.prefix(4)), artistRows: artists, trackRows: tracks)
    }

    /// Resolves every cover `data` names, at most `concurrency` at a time: the library's own cover first, else a
    /// cover the Recap already fetched, else Last.fm's album picture when the chart carries one. An entry with no
    /// picture keeps its slot as nothing and is drawn as a monogram.
    static func resolve(for data: RecapData, index: RecapLibraryIndex, concurrency: Int = 6) async -> ChartShareArtwork {
        let started = ContinuousClock.now
        var lookups: [CoverLookup] = []
        lookups += data.topArtists.map { artist in
            let album = index.representativeAlbum(forArtist: artist.name)
            return CoverLookup(title: album?.title, artist: album?.artist ?? artist.name, remoteURL: nil)
        }
        lookups += data.topAlbums.map { album in
            let local = index.album(name: album.name, artist: album.artistName)
            return CoverLookup(title: local?.title ?? album.name, artist: local?.artist ?? album.artistName, remoteURL: album.imageURL)
        }
        lookups += data.topTracks.map { track in
            let local = index.track(title: track.name, artist: track.artistName)
            let fallback = index.representativeAlbum(forArtist: track.artistName)
            return CoverLookup(title: local?.albumTitle ?? fallback?.title, artist: local?.artist ?? track.artistName, remoteURL: nil)
        }

        var images = [PlatformImage?](repeating: nil, count: lookups.count)
        await withTaskGroup(of: (Int, PlatformImage?).self) { group in
            var next = 0
            func enqueue() {
                guard next < lookups.count else { return }
                let position = next
                let lookup = lookups[position]
                next += 1
                group.addTask { (position, await lookup.image()) }
            }
            for _ in 0..<min(concurrency, lookups.count) { enqueue() }
            while let (position, image) = await group.next() {
                images[position] = image
                enqueue()
            }
        }

        let artistEnd = data.topArtists.count
        let albumEnd = artistEnd + data.topAlbums.count
        let artwork = ChartShareArtwork(
            artists: Array(images[0..<artistEnd]),
            albums: Array(images[artistEnd..<albumEnd]),
            tracks: Array(images[albumEnd...])
        )
        MidgarLog.info(
            "Chart share covers for \(data.period.rawValue): \(images.compactMap { $0 }.count)/\(images.count) in \(started.duration(to: .now).formatted(.units(allowed: [.milliseconds])))",
            category: .performance
        )
        return artwork
    }

    nonisolated private struct CoverLookup: Sendable {
        let title: String?
        let artist: String
        let remoteURL: String?

        func image() async -> PlatformImage? {
            if let title {
                #if canImport(UIKit)
                if let thumb = AsyncImageView.thumbnailCache.object(forKey: AsyncImageView.albumKey(title: title, artist: artist) as NSString) {
                    return thumb
                }
                #endif
                if let local = StoryArtwork.albumImage(title: title, artist: artist) { return local }
            }
            guard let remoteURL, let url = URL(string: remoteURL) else { return nil }
            if let cached = await ImageCache.shared.loadImage(forKey: remoteURL) { return cached }
            guard let data = try? await RemoteImageClient().data(from: url).0,
                  let image = ImageCache.shared.imageFromData(data) else { return nil }
            ImageCache.shared.store(image, forKey: remoteURL)
            return image
        }
    }
}
