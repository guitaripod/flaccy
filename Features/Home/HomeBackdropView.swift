import FlaccyCore
import UIKit

/// The hero's cover, enlarged and blurred once, fading into the page by about
/// 640 pt. The blur is rendered a single time per cover and cached, never per
/// frame, and again when the cover is found or changed.
final class HomeBackdropView: UIView {

    static let fadeHeight: CGFloat = 640

    nonisolated(unsafe) private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 12
        return cache
    }()

    private let imageView = UIImageView()
    private let fade = CAGradientLayer()
    private var album: Album?
    private var shownKey: String?
    /// How light the blur is, which says how strongly the page may wear it.
    private var light = 0.0
    private var token = UUID()
    private var artworkObserver: ArtworkChangeObserver?

    override init(frame: CGRect) {
        super.init(frame: frame)
        artworkObserver = ArtworkChangeObserver { [weak self] change in
            guard let self, let album, change.concerns(album.title) else { return }
            shownKey = nil
            show(album: album)
        }
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.alpha = 0
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        fade.colors = [UIColor.black.cgColor, UIColor.clear.cgColor]
        fade.startPoint = CGPoint(x: 0.5, y: 0)
        fade.endPoint = CGPoint(x: 0.5, y: 1)
        layer.mask = fade
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: HomeBackdropView, _) in
            if view.imageView.alpha > 0 { view.imageView.alpha = view.strength }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        fade.frame = bounds
    }

    /// Tints the page with `album`'s cover, or clears it with nil.
    func show(album: Album?) {
        self.album = album
        guard let album else {
            shownKey = nil
            token = UUID()
            UIView.animate(withDuration: 0.3) { self.imageView.alpha = 0 }
            return
        }
        guard let current = begin("\(AlbumArtworkCache.shared.replacements)\0\(album.id)") else { return }
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: album.title, artist: album.artist) { [weak self] image in
            guard let image else { return }
            self?.blur(image, current)
        }
    }

    /// Tints the page with a cover the library does not have, known by `key`.
    func show(_ cover: UIImage, key: String) {
        guard let current = begin(key) else { return }
        blur(cover, current)
    }

    /// Notes that the cover `key` stands for is wanted now: `nil` when it is on already or its blur is at hand.
    private func begin(_ key: String) -> UUID? {
        guard key != shownKey else { return nil }
        shownKey = key
        token = UUID()
        guard let cached = Self.cache.object(forKey: key as NSString) else { return token }
        present(cached)
        return nil
    }

    private func blur(_ image: UIImage, _ current: UUID) {
        guard let key = shownKey, token == current else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let blurred = CoverBlur.blurred(image) else { return }
            Self.cache.setObject(blurred, forKey: key as NSString)
            DispatchQueue.main.async {
                guard let self, self.token == current else { return }
                self.present(blurred)
            }
        }
    }

    private var strength: CGFloat {
        Discover.Wash.strength(light, isDark: traitCollection.userInterfaceStyle == .dark)
    }

    private func present(_ image: UIImage) {
        imageView.image = image
        light = image.cgImage.map(CoverLight.of) ?? 0
        UIView.animate(withDuration: 0.4) { self.imageView.alpha = self.strength }
    }
}
