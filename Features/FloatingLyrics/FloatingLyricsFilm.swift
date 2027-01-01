import CoreGraphics
import FlaccyCore
import FlaccyEngine
import Foundation

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Everything the floating lyrics show over one song. It goes from the main thread to the queue that draws it whole and is never
/// changed, and its pictures and colours are immutable, which the compiler cannot see.
nonisolated struct FloatingLyricsFilm: @unchecked Sendable {

    /// Tells one film from another.
    var id: Int
    var title: String
    var artist: String
    /// Why there are no words to follow.
    var note: String?
    var cover: CGImage?
    /// The two lights of the cover, as behind Now Playing.
    var lights: [PlatformColor]
    var timeline = FloatingLyricsTimeline()
}

/// Reads what the floating lyrics need about the playing song: its words, with the person's correction, its cover and the cover's
/// colours. Each answer makes a new film.
@MainActor
final class FloatingLyricsReader {

    private(set) var film: FloatingLyricsFilm?
    private(set) var words = FloatingLyricsPresence.Words.none
    var onFilm: (() -> Void)?

    private var load: LyricsLoad?
    private var songKey: String?
    private var songs = 0
    private var films = 0
    private static let plainLights = lights(of: ArtworkPaletteExtractor.fallbackPalette(seed: "Flaccy"))

    /// Reads `track` unless it is the one already read. `true` when it is another song.
    @discardableResult
    func read(_ track: Track) -> Bool {
        let key = "\(track.fileURL)|\(track.title)|\(track.artist)"
        guard key != songKey else { return false }
        songKey = key
        songs += 1
        words = .looking
        let mine = songs
        put(FloatingLyricsFilm(
            id: 0, title: track.title, artist: track.artist, note: LyricsStatusCopy.searching.title, lights: film?.lights ?? Self.plainLights
        ))
        let updates = LyricsService.shared.lyricsUpdates(
            track: track.title, artist: track.artist, album: track.albumTitle, fileURL: track.fileURL, duration: track.duration
        )
        load = LyricsLoad(Task { [weak self] in
            for await outcome in updates {
                guard let self, mine == self.songs else { return }
                self.take(outcome, of: track)
            }
        })
        readCover(of: track, song: mine)
        return true
    }

    /// Takes over a correction made to the words while they float.
    func setOffset(_ offset: TimeInterval) {
        guard var film, film.timeline.offset != offset else { return }
        film.timeline.offset = offset
        put(film)
    }

    func forget() {
        load = nil
        songs += 1
        songKey = nil
        film = nil
        words = .none
    }

    private func put(_ film: FloatingLyricsFilm) {
        films += 1
        self.film = film
        self.film?.id = films
        onFilm?()
    }

    private func readCover(of track: Track, song: Int) {
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: track.albumTitle, artist: track.credit) { [weak self] image in
            guard let image else { return }
            let seed = "\(track.albumTitle)\u{0}\(track.credit)"
            ArtworkPaletteExtractor.palette(for: image, cacheKey: seed, fallbackSeed: seed) { palette in
                guard let self, song == self.songs, var film = self.film else { return }
                film.cover = image.cgImage
                film.lights = Self.lights(of: palette)
                self.put(film)
            }
        }
    }

    private func take(_ outcome: LyricsOutcome, of track: Track) {
        guard var film else { return }
        film.timeline = FloatingLyricsTimeline()
        switch outcome {
        case .found(let found) where found.document.instrumental: film.note = LyricsStatusCopy.instrumental.title
        case .found(let found) where found.document.isEmpty: film.note = LyricsStatusCopy.missing(song: track.title).title
        case .found(let found) where !found.document.hasSynced: film.note = String(localized: "These lyrics aren't timed")
        case .found(let found):
            film.note = nil
            film.timeline = FloatingLyricsTimeline(document: found.document, offset: found.offsetSeconds)
        case .missing: film.note = LyricsStatusCopy.missing(song: track.title).title
        case .failed(let failure): film.note = LyricsStatusCopy.failed(failure).title
        }
        words = film.timeline.sings ? .timed : .none
        put(film)
    }

    private static func lights(of palette: ArtworkPalette) -> [PlatformColor] {
        let colors = palette.colors
        return [colors.first, colors.count > 2 ? colors[2] : colors.last].compactMap { $0.map(toned) }
    }

    /// A colour strong enough to be seen behind white words and never so bright that they are lost on it.
    private static func toned(_ color: PlatformColor) -> PlatformColor {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        #if canImport(UIKit)
        guard color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else { return color }
        #else
        guard let color = color.usingColorSpace(.sRGB) else { return color }
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        #endif
        return PlatformColor(hue: hue, saturation: min(saturation, 0.85), brightness: min(max(brightness, 0.35), 0.7), alpha: 1)
    }
}
