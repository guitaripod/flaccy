import CoreImage
import FlaccyCore
import UIKit

/// The hero's cover, enlarged and blurred once, fading into the page by about
/// 640 pt. The blur is rendered a single time per cover and cached, never per
/// frame, and again when the cover is found or changed.
final class HomeBackdropView: UIView {

    static let fadeHeight: CGFloat = 640
    nonisolated private static let blurSide: CGFloat = 96
    nonisolated private static let blurRadius: CGFloat = 10

    nonisolated(unsafe) private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 12
        return cache
    }()

    nonisolated private static let context = CIContext(options: [.useSoftwareRenderer: false])

    private let imageView = UIImageView()
    private let fade = CAGradientLayer()
    private var album: Album?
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
        let key = "\(AlbumArtworkCache.shared.replacements)\0\(album.id)"
        guard key != shownKey else { return }
        shownKey = key
        let current = UUID()
        token = current
        if let cached = Self.cache.object(forKey: key as NSString) {
            present(cached)
            return
        }
        AlbumArtworkCache.shared.loadThumbnail(forAlbum: album.title, artist: album.artist) { [weak self] image in
            guard let image else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                guard let blurred = Self.blurred(image) else { return }
                Self.cache.setObject(blurred, forKey: key as NSString)
                DispatchQueue.main.async {
                    guard let self, self.token == current else { return }
                    self.present(blurred)
                }
            }
        }
    }

    private func present(_ image: UIImage) {
        imageView.image = image
        let opacity: CGFloat = traitCollection.userInterfaceStyle == .dark ? 0.6 : 0.4
        UIView.animate(withDuration: 0.4) { self.imageView.alpha = opacity }
    }

    /// The rect that covers a `side` square with `size` without distorting it, centered so the
    /// square crops the overflow the way every cover view does.
    nonisolated private static func aspectFillRect(for size: CGSize, side: CGFloat) -> CGRect {
        guard size.width > 0, size.height > 0 else { return CGRect(x: 0, y: 0, width: side, height: side) }
        let scale = side / min(size.width, size.height)
        let width = size.width * scale
        let height = size.height * scale
        return CGRect(x: (side - width) / 2, y: (side - height) / 2, width: width, height: height)
    }

    nonisolated private static func blurred(_ image: UIImage) -> UIImage? {
        let side = blurSide
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        let small = renderer.image { _ in image.draw(in: aspectFillRect(for: image.size, side: side)) }
        guard let input = CIImage(image: small), let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(blurRadius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let cgImage = context.createCGImage(output, from: input.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
