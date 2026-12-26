import FlaccyCore
import MidgarCore
import MidgarUI
import UIKit

/// One tile of the background sheet: a picture found online, upright like the screen it would fill, or one of the ways that
/// need no search, lower and with a symbol and a word. The one behind the player wears a ring and a checkmark.
final class BackdropTileCell: UICollectionViewCell {

    /// The small copies of the pictures on screen lately, so scrolling back loads nothing twice.
    private static let thumbnails = {
        let cache = NSCache<NSURL, UIImage>()
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()
    private static let thumbnailPixels: CGFloat = 500
    private static let breath = "breath"

    static func thumbnail(of picture: BackdropPicture) -> UIImage? {
        thumbnails.object(forKey: picture.thumbnail as NSURL)
    }

    private let imageView = UIImageView()
    private let shade = UIView()
    private let symbolView = UIImageView()
    private let caption = WholeWordLabel()
    private let ring = UIView()
    private let check = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
    private lazy var words = UIStackView(arrangedSubviews: [symbolView, caption])
    private var loading: Task<Void, Never>?
    /// The picture on its way, which a new ring around the tile must not send for again.
    private var awaited: BackdropPicture.ID?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.clipsToBounds = true
        contentView.backgroundColor = UIColor.white.withAlphaComponent(0.1)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        shade.backgroundColor = UIColor.black.withAlphaComponent(0.5)
        ring.layer.borderWidth = 3
        symbolView.tintColor = .white
        symbolView.contentMode = .center
        symbolView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        caption.font = .scaled(.caption1, size: 12, weight: .semibold, maxSize: 20)
        caption.textColor = .white
        caption.textAlignment = .center
        caption.numberOfLines = 2
        words.axis = .vertical
        words.spacing = 5
        check.layer.shadowColor = UIColor.black.cgColor
        check.layer.shadowOpacity = 0.35
        check.layer.shadowRadius = 3
        check.layer.shadowOffset = .zero
        for layer in [contentView.layer, ring.layer] {
            layer.themedCornerRadius = 14
            layer.cornerCurve = .continuous
        }
        for part in [imageView, shade, ring] {
            part.frame = contentView.bounds
            part.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            contentView.addSubview(part)
        }
        for part in [words, check] {
            part.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(part)
        }
        NSLayoutConstraint.activate([
            words.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            words.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 6),
            words.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -6),
            check.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            check.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
        ])
        isAccessibilityElement = true
        wearAccent()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        wearAccent()
    }

    private func wearAccent() {
        ring.layer.borderColor = tintColor.cgColor
        check.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
            .applying(UIImage.SymbolConfiguration(paletteColors: [.flaccyOnAccent, tintColor]))
    }

    override var isHighlighted: Bool {
        didSet { contentView.midgarShowsPress(isHighlighted) }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        stopLoading()
        breathe(false)
    }

    private func stopLoading() {
        loading?.cancel()
        awaited = nil
    }

    /// A tile with a word on it, over `image` when there is one.
    func configure(symbol: String, title: String, image: UIImage?, isSelected: Bool) {
        show(image, title: title, isSelected: isSelected)
        symbolView.image = UIImage(systemName: symbol)
        caption.text = title
        words.isHidden = false
        shade.isHidden = image == nil
    }

    /// A picture from the search, loaded when its tile comes on screen. `onMissing` hears when there is none to be had.
    func configure(_ picture: BackdropPicture, isSelected: Bool, onMissing: @escaping () -> Void) {
        guard awaited != picture.id else { return mark(isSelected) }
        stopLoading()
        let kept = Self.thumbnail(of: picture)
        show(kept, title: [picture.title, picture.credit].filter { !$0.isEmpty }.joined(separator: ", "), isSelected: isSelected)
        words.isHidden = true
        shade.isHidden = true
        guard kept == nil else { return }
        awaited = picture.id
        breathe(true)
        loading = Task { [weak self] in
            let image = await Self.load(picture)
            guard !Task.isCancelled else { return }
            self?.awaited = nil
            guard let image else { return onMissing() }
            guard let self else { return }
            breathe(false)
            UIView.transition(with: imageView, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.imageView.image = image
            }
        }
    }

    /// Holds the place of a picture that is on its way.
    func configureAsPlaceholder() {
        show(nil, title: "", isSelected: false)
        words.isHidden = true
        shade.isHidden = true
        isAccessibilityElement = false
        breathe(true)
    }

    private func show(_ image: UIImage?, title: String, isSelected: Bool) {
        breathe(false)
        imageView.image = image
        isAccessibilityElement = true
        accessibilityLabel = title
        mark(isSelected)
    }

    private func mark(_ isSelected: Bool) {
        ring.isHidden = !isSelected
        check.isHidden = !isSelected
        accessibilityTraits = isSelected ? [.button, .selected] : .button
    }

    private func breathe(_ breathes: Bool) {
        contentView.layer.removeAnimation(forKey: Self.breath)
        guard breathes, !UIAccessibility.isReduceMotionEnabled else { return }
        let breath = CABasicAnimation(keyPath: "opacity")
        breath.preferredFrameRateRange = MidgarFrameRate.ambient.range()
        breath.fromValue = 1
        breath.toValue = 0.45
        breath.duration = 0.8
        breath.autoreverses = true
        breath.repeatCount = .infinity
        contentView.layer.add(breath, forKey: Self.breath)
    }

    private static func load(_ picture: BackdropPicture) async -> UIImage? {
        guard let data = try? await BackdropPictureClient().data(from: picture.thumbnail) else { return nil }
        let pixels = thumbnailPixels
        let image = await Task.detached(priority: .userInitiated) { AlbumArtworkCache.decode(data, maxPixelSize: pixels) }.value
        if let image {
            let cost = (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0)
            thumbnails.setObject(image, forKey: picture.thumbnail as NSURL, cost: cost)
        }
        return image
    }
}
