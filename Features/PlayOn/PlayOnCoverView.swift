import UIKit

/// The cover of a song on the Play On sheet, this device's or another's: a note until it is found, or a device's symbol when
/// there is no song.
final class PlayOnCoverView: CoverImageView {

    private var shown: String?

    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        layer.cornerCurve = .continuous
        backgroundColor = .flaccyTertiaryFill
        tintColor = .flaccySecondaryLabel
        preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 24, weight: .medium)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(album: String, artist: String) {
        let key = "\(album)\u{0}\(artist)"
        guard key != shown else { return }
        shown = key
        show(AlbumArtworkCache.shared.thumbnail(forAlbum: album, artist: artist))
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: album, artist: artist) { [weak self] found in
            guard let self, self.shown == key, let found else { return }
            self.show(found)
        }
    }

    func show(symbol: String) {
        guard symbol != shown else { return }
        shown = symbol
        contentMode = .center
        image = UIImage(systemName: symbol)
    }

    private func show(_ cover: UIImage?) {
        contentMode = cover == nil ? .center : .scaleAspectFill
        image = cover ?? UIImage(systemName: "music.note")
    }
}
