import FlaccyCore
import UIKit

/// What a cover shows: one album, a playlist's own picture or the four albums it is made of, or a plain symbol.
nonisolated enum TVCover: Hashable, Sendable {

    nonisolated struct Key: Hashable, Sendable {
        let title: String
        let artist: String

        init(title: String, artist: String) {
            self.title = title
            self.artist = artist
        }

        init(_ album: Album) {
            self.init(title: album.title, artist: album.artist)
        }
    }

    case album(Key)
    case mosaic(id: String, [Key])
    case artist(String, album: Key?)
    case symbol(String, seed: String)

    static func album(_ album: Album) -> TVCover { .album(Key(album)) }

    /// The album the light behind the screen takes its colours from.
    var lead: Key? {
        switch self {
        case .album(let key): key
        case .mosaic(_, let keys): keys.first
        case .artist(_, let key): key
        case .symbol: nil
        }
    }

    /// Whether `change` may have given this a picture, or another one.
    func isConcerned(by change: CoverChange) -> Bool {
        switch self {
        case .album(let key): change.concerns(key.title)
        case .mosaic(_, let keys): keys.contains { change.concerns($0.title) }
        case .artist(_, let key): key.map { change.concerns($0.title) } ?? false
        case .symbol: false
        }
    }

    /// The symbol drawn where there is no picture.
    var placeholder: String {
        switch self {
        case .symbol(let name, _): name
        case .artist: "music.microphone"
        case .album, .mosaic: "music.note"
        }
    }

    var cacheKey: String {
        switch self {
        case .album(let key): "a\u{0}\(key.title)\u{0}\(key.artist)"
        case .mosaic(let id, let keys): "m\u{0}\(id)\u{0}" + keys.map { "\($0.title)\u{0}\($0.artist)" }.joined(separator: "\u{0}")
        case .artist(let name, _): "p\u{0}\(name)"
        case .symbol(let name, let seed): "s\u{0}\(name)\u{0}\(seed)"
        }
    }
}

/// Covers with their corners already cut, drawn off the main thread and kept in memory: the focus engine lifts and tilts the
/// picture itself, so the corners have to be part of it.
@MainActor
final class TVCoverStore {

    static let shared = TVCoverStore()

    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 160 * 1024 * 1024
        return cache
    }()

    private init() {
        NotificationCenter.default.addObserver(
            forName: AlbumArtworkCache.didChangeNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { TVCoverStore.shared.cache.removeAllObjects() } }
    }

    func cached(_ cover: TVCover, side: CGFloat, corner: CGFloat) -> UIImage? {
        cache.object(forKey: Self.key(cover, side, corner))
    }

    func image(_ cover: TVCover, side: CGFloat, corner: CGFloat, scale: CGFloat) async -> UIImage {
        let key = Self.key(cover, side, corner)
        if let known = cache.object(forKey: key) { return known }
        let pictures: [UIImage]
        switch cover {
        case .album(let album): pictures = await Self.load(album, large: side > 300).map { [$0] } ?? []
        case .mosaic(_, let albums):
            var found: [UIImage] = []
            for album in albums.prefix(4) {
                if let picture = await Self.load(album, large: false) { found.append(picture) }
            }
            pictures = found
        case .artist(let name, let album):
            var picture = await ArtistImageService.shared.image(for: name)
            if picture == nil, let album { picture = await Self.load(album, large: false) }
            pictures = picture.map { [$0] } ?? []
        case .symbol: pictures = []
        }
        let palette = ArtworkPaletteExtractor.fallbackPalette(seed: cover.cacheKey)
        let symbol = cover.placeholder
        let drawn = await Self.draw(pictures, palette: palette, symbol: symbol, side: side, corner: corner, scale: scale)
        let pixels = Int(side * scale)
        if !pictures.isEmpty || cover.lead == nil { cache.setObject(drawn, forKey: key, cost: pixels * pixels * 4) }
        return drawn
    }

    private static func key(_ cover: TVCover, _ side: CGFloat, _ corner: CGFloat) -> NSString {
        "\(Int(side))|\(Int(corner))|\(cover.cacheKey)" as NSString
    }

    private static func load(_ album: TVCover.Key, large: Bool) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let done: (UIImage?) -> Void = { continuation.resume(returning: $0) }
            if large {
                AlbumArtworkCache.shared.loadArtwork(forAlbum: album.title, artist: album.artist, completion: done)
            } else {
                AlbumArtworkCache.shared.loadThumbnail(forAlbum: album.title, artist: album.artist, completion: done)
            }
        }
    }

    @concurrent
    private static func draw(
        _ pictures: [UIImage], palette: ArtworkPalette, symbol: String, side: CGFloat, corner: CGFloat, scale: CGFloat
    ) async -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let frame = CGRect(x: 0, y: 0, width: side, height: side)
        return UIGraphicsImageRenderer(size: frame.size, format: format).image { context in
            UIBezierPath(roundedRect: frame, cornerRadius: corner).addClip()
            switch pictures.count {
            case 0: drawBlank(palette, symbol: symbol, in: frame, context: context.cgContext)
            case 1, 2, 3: pictures[0].draw(in: frame.filling(pictures[0].size))
            default:
                for (index, picture) in pictures.prefix(4).enumerated() {
                    let half = side / 2
                    let tile = CGRect(x: CGFloat(index % 2) * half, y: CGFloat(index / 2) * half, width: half, height: half)
                    context.cgContext.saveGState()
                    UIRectClip(tile)
                    picture.draw(in: tile.filling(picture.size))
                    context.cgContext.restoreGState()
                }
            }
        }
    }

    nonisolated private static func drawBlank(_ palette: ArtworkPalette, symbol: String, in frame: CGRect, context: CGContext) {
        let colors = palette.colors.prefix(2).map(\.cgColor) as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: frame.width, y: frame.height), options: [])
        }
        UIColor(white: 0, alpha: 0.28).setFill()
        context.fill(frame)
        let configuration = UIImage.SymbolConfiguration(pointSize: frame.width * 0.32, weight: .semibold)
        guard let glyph = UIImage(systemName: symbol, withConfiguration: configuration)?
            .withTintColor(UIColor(white: 1, alpha: 0.82), renderingMode: .alwaysOriginal) else { return }
        glyph.draw(at: CGPoint(x: frame.midX - glyph.size.width / 2, y: frame.midY - glyph.size.height / 2))
    }
}

private extension CGRect {
    /// Where a picture of `size` is drawn to fill this square, its middle kept.
    nonisolated func filling(_ size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return self }
        let scale = max(width / size.width, height / size.height)
        let drawn = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: midX - drawn.width / 2, y: midY - drawn.height / 2, width: drawn.width, height: drawn.height)
    }
}

/// A cover on the screen. Inside something that takes the focus it lifts, tilts and shines as covers do across the Apple TV.
final class TVCoverView: UIImageView {

    private var shown: TVCover?
    private var loading: Task<Void, Never>?
    private let side: CGFloat
    private let corner: CGFloat

    init(side: CGFloat, corner: CGFloat = TVMetrics.coverCorner, liftsOnFocus: Bool = true) {
        self.side = side
        self.corner = corner
        super.init(frame: CGRect(x: 0, y: 0, width: side, height: side))
        adjustsImageWhenAncestorFocused = liftsOnFocus
        masksFocusEffectToContents = corner >= side / 2
        contentMode = .scaleAspectFit
        translatesAutoresizingMaskIntoConstraints = false
        NotificationCenter.default.addObserver(
            self, selector: #selector(coversChanged), name: AlbumArtworkCache.didChangeNotification, object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var intrinsicContentSize: CGSize { CGSize(width: side, height: side) }

    /// Shows `cover`, fading it in when it had to be read. A cell that is used again never shows the last cover meanwhile.
    func show(_ cover: TVCover, crossfades: Bool = false) {
        guard cover != shown || image == nil else { return }
        shown = cover
        loading?.cancel()
        if let known = TVCoverStore.shared.cached(cover, side: side, corner: corner) {
            set(known, fades: crossfades)
            return
        }
        if !crossfades {
            image = nil
            showsPlate(true)
        }
        loading = Task { [weak self, side, corner] in
            let scale = self?.traitCollection.displayScale ?? 2
            let picture = await TVCoverStore.shared.image(cover, side: side, corner: corner, scale: max(scale, 1))
            guard !Task.isCancelled, let self, self.shown == cover else { return }
            self.set(picture, fades: true)
        }
    }

    /// Reads the cover again when it was changed, or was missing and has arrived.
    @objc private func coversChanged(_ note: Notification) {
        guard let cover = shown, cover.isConcerned(by: CoverChange(note)) else { return }
        shown = nil
        show(cover, crossfades: true)
    }

    /// The faint shape a cover leaves while it is on its way.
    private func showsPlate(_ shows: Bool) {
        backgroundColor = shows ? TVColor.platter : nil
        layer.cornerRadius = shows ? corner : 0
    }

    private func set(_ picture: UIImage, fades: Bool) {
        showsPlate(false)
        guard fades, window != nil else {
            image = picture
            return
        }
        UIView.transition(with: self, duration: TVMetrics.Duration.fade, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            self.image = picture
        }
    }
}
