import FlaccyCore
import UIKit

/// The hero's cover, enlarged and blurred once, fading into the page by about
/// 640 pt. The blur is rendered a single time per cover and cached, never per
/// frame, and again when the cover is found or changed. A light page gets the
/// cover's colours as a pastel.
final class HomeBackdropView: UIView {

    /// One cover's wash for a dark page and for a light one.
    nonisolated private final class Wash: Sendable {

        let dark: UIImage
        let light: UIImage
        /// How strongly a dark page may wear its own for its words to stand out from it.
        let strength: Double

        init?(of cover: UIImage) {
            guard let blurred = CoverBlur.blurred(cover), let colours = blurred.cgImage, let pastel = CoverWash.picture(of: colours) else { return nil }
            dark = blurred
            light = UIImage(cgImage: pastel)
            strength = Discover.Wash.strength(CoverLight.of(colours))
        }
    }

    static let fadeHeight: CGFloat = 640

    /// An `NSCache` takes calls from any thread.
    nonisolated(unsafe) private static let cache: NSCache<NSString, Wash> = {
        let cache = NSCache<NSString, Wash>()
        cache.countLimit = 12
        return cache
    }()

    private let imageView = UIImageView()
    private let fade = CAGradientLayer()
    private var album: Album?
    private var wash: Wash?
    private var shownKey: String?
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
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: HomeBackdropView, _) in
            self.paint()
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
            wash = nil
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
            guard let wash = Wash(of: image) else { return }
            Self.cache.setObject(wash, forKey: key as NSString)
            DispatchQueue.main.async {
                guard let self, self.token == current else { return }
                self.present(wash)
            }
        }
    }

    private func present(_ wash: Wash) {
        self.wash = wash
        UIView.animate(withDuration: 0.4) { self.paint() }
    }

    /// Lays the wash that belongs to the page's look, light or dark.
    private func paint() {
        guard let wash else { return }
        let isDark = traitCollection.userInterfaceStyle == .dark
        imageView.image = isDark ? wash.dark : wash.light
        imageView.alpha = isDark ? wash.strength : 0.9
    }
}
