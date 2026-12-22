import FlaccyCore
import UIKit

/// Cover art for anything Home lists: one album fills the square, several
/// share it as a mosaic, and a radio with no albums behind it shows its glyph.
final class HomeArtView: UIView {

    private let mosaic: StackedArtworkMosaicView
    private let symbolView = UIImageView()
    private var shownAlbums: [Album] = []
    private var shownGlyph: String?
    private var shownCovers: [UIImage] = []
    private var token = UUID()
    private var artworkObserver: ArtworkChangeObserver?

    init(cornerRadius: CGFloat, showsShadow: Bool = false, placeholderPointSize: CGFloat = 28) {
        mosaic = StackedArtworkMosaicView(
            cornerRadius: cornerRadius, showsShadow: showsShadow, placeholderPointSize: placeholderPointSize
        )
        super.init(frame: .zero)
        artworkObserver = ArtworkChangeObserver { [weak self] in self?.coverChanged($0) }
        mosaic.isAccessibilityElement = false
        mosaic.artworkElement.isAccessibilityElement = false
        mosaic.translatesAutoresizingMaskIntoConstraints = false
        addSubview(mosaic)

        symbolView.contentMode = .center
        symbolView.tintColor = .white
        symbolView.isHidden = true
        symbolView.shapeAsCover(radius: cornerRadius)
        symbolView.clipsToBounds = true
        symbolView.backgroundColor = UIColor(red: 0.30, green: 0.27, blue: 0.62, alpha: 1)
        symbolView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(symbolView)

        NSLayoutConstraint.activate([
            mosaic.topAnchor.constraint(equalTo: topAnchor),
            mosaic.leadingAnchor.constraint(equalTo: leadingAnchor),
            mosaic.trailingAnchor.constraint(equalTo: trailingAnchor),
            mosaic.bottomAnchor.constraint(equalTo: bottomAnchor),
            symbolView.topAnchor.constraint(equalTo: topAnchor),
            symbolView.leadingAnchor.constraint(equalTo: leadingAnchor),
            symbolView.trailingAnchor.constraint(equalTo: trailingAnchor),
            symbolView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The square of covers while it shows any, for a page that grows out of it.
    var zoomCover: UIView? { shownAlbums.isEmpty ? nil : mosaic.artworkElement }

    /// Shows `albums`' covers, or `glyph` on a tinted square when there are
    /// none to show. Asking for what is already on screen changes nothing.
    func show(albums: [Album], glyph: String? = nil) {
        guard albums.map(\.id) != shownAlbums.map(\.id) || glyph != shownGlyph else { return }
        shownAlbums = albums
        shownGlyph = glyph
        token = UUID()
        guard !albums.isEmpty else {
            setCovers([])
            symbolView.isHidden = glyph == nil
            if let glyph {
                let size = max(bounds.height, 56) * 0.34
                symbolView.image = UIImage(
                    systemName: glyph, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .semibold)
                )
            }
            return
        }
        symbolView.isHidden = true
        let first = albums.map { AlbumArtworkCache.shared.thumbnail(forAlbum: $0.title, artist: $0.artist) }
        if first.allSatisfy({ $0 != nil }) {
            setCovers(first.compactMap { $0 })
            return
        }
        loadCovers(of: albums)
    }

    private func coverChanged(_ change: CoverChange) {
        guard shownAlbums.contains(where: { change.concerns($0.title) }) else { return }
        token = UUID()
        loadCovers(of: shownAlbums)
    }

    private func setCovers(_ covers: [UIImage]) {
        guard !covers.elementsEqual(shownCovers, by: ===) else { return }
        shownCovers = covers
        mosaic.setCovers(covers)
    }

    private func loadCovers(of albums: [Album]) {
        let current = token
        let group = DispatchGroup()
        var loaded = [Int: UIImage]()
        for (index, album) in albums.enumerated() {
            group.enter()
            AlbumArtworkCache.shared.loadThumbnail(forAlbum: album.title, artist: album.artist) { image in
                if let image { loaded[index] = image }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self, self.token == current else { return }
            self.setCovers(loaded.keys.sorted().compactMap { loaded[$0] })
        }
    }

    func reset() {
        token = UUID()
        shownAlbums = []
        shownGlyph = nil
        setCovers([])
        symbolView.isHidden = true
    }
}
