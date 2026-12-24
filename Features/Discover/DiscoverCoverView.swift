import FlaccyCore
import MidgarUI
import UIKit

/// A cover of Discover's: the colour it is mostly in until it comes, then the picture, decoded to the pixels it takes. An
/// album without one shows its name on a colour of its own.
final class DiscoverCoverView: UIView {

    private let picture = CoverImageView()
    private let blank = DiscoverBlankCover()
    private var loading: Task<Void, Never>?
    private var shown: String?

    /// Called with the picture once it is there, for a page that takes its colours from it.
    var onPicture: ((UIImage) -> Void)?

    init(radius: CGFloat) {
        super.init(frame: .zero)
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.shapeAsCover(radius: radius)
        picture.translatesAutoresizingMaskIntoConstraints = false
        blank.translatesAutoresizingMaskIntoConstraints = false
        addSubview(picture)
        picture.addSubview(blank)
        NSLayoutConstraint.activate([
            picture.topAnchor.constraint(equalTo: topAnchor),
            picture.leadingAnchor.constraint(equalTo: leadingAnchor),
            picture.trailingAnchor.constraint(equalTo: trailingAnchor),
            picture.bottomAnchor.constraint(equalTo: bottomAnchor),
            blank.topAnchor.constraint(equalTo: topAnchor),
            blank.leadingAnchor.constraint(equalTo: leadingAnchor),
            blank.trailingAnchor.constraint(equalTo: trailingAnchor),
            blank.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The cover as it is on screen, for the page it opens to grow out of.
    var zoomCover: UIView? { window == nil ? nil : picture }

    var image: UIImage? { picture.image }

    /// Shows the cover of `album` where it is `side` points wide. `meanwhile` stands in until it has come.
    func show(_ album: Discover.Album, side: CGFloat, meanwhile: UIImage? = nil) {
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : UITraitCollection.current.displayScale
        let pixels = Int((side * max(scale, 1)).rounded(.up))
        let wanted = album.art.isEmpty ? album.id : "\(album.art)@\(pixels)"
        guard wanted != shown else { return }
        reset()
        shown = wanted
        picture.backgroundColor = album.colour == 0 ? .flaccyFill : UIColor(cover: album.colour)
        blank.isHidden = !album.art.isEmpty
        guard !album.art.isEmpty else { return blank.show(album, side: side) }
        if let held = DiscoverCovers.shared.held(album.art, pixels: pixels) {
            take(UIImage(cgImage: held), at: wanted, fades: false)
            return
        }
        picture.image = meanwhile
        loading = Task { [weak self] in
            guard let cover = await DiscoverCovers.shared.cover(album.art, pixels: pixels), !Task.isCancelled else { return }
            self?.take(UIImage(cgImage: cover), at: wanted, fades: meanwhile == nil)
        }
    }

    private func take(_ cover: UIImage, at wanted: String, fades: Bool) {
        guard shown == wanted else { return }
        if fades { picture.fadeIn(cover) } else { picture.image = cover }
        onPicture?(cover)
    }

    func reset() {
        loading?.cancel()
        loading = nil
        shown = nil
        picture.image = nil
    }
}

extension UIColor {

    /// The colour a cover is mostly in, as the catalogue writes it: 0xRRGGBB.
    convenience init(cover packed: UInt32) {
        self.init(
            red: CGFloat(packed >> 16 & 0xFF) / 255, green: CGFloat(packed >> 8 & 0xFF) / 255, blue: CGFloat(packed & 0xFF) / 255, alpha: 1
        )
    }

    /// Places won in a ranking: green, deep enough on a light page to read at the size of the mark.
    static let discoverGain = UIColor { $0.userInterfaceStyle == .dark ? .systemGreen : UIColor(red: 0, green: 0.36, blue: 0.12, alpha: 1) }

    /// Places lost in a ranking, and the month on a leaf of the calendar.
    static let discoverLoss = UIColor { $0.userInterfaceStyle == .dark ? .systemRed : UIColor(red: 0.7, green: 0.06, blue: 0.06, alpha: 1) }
}

/// What the critics gave an album out of 100, in a small dark capsule on its cover.
final class DiscoverScoreBadge: UIView {

    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black.withAlphaComponent(0.66)
        layer.cornerCurve = .continuous
        layer.cornerRadius = 6
        isUserInteractionEnabled = false
        label.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .monospacedDigitSystemFont(ofSize: 12, weight: .bold), maximumPointSize: 17)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ score: Int) {
        isHidden = score == 0
        let star = NSTextAttachment(image: UIImage(systemName: "star.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 8.5, weight: .bold))?
            .withTintColor(.systemYellow, renderingMode: .alwaysOriginal) ?? UIImage())
        star.bounds = CGRect(x: 0, y: 0.5, width: 9.5, height: 9)
        let text = NSMutableAttributedString(attachment: star)
        text.append(NSAttributedString(string: " \(score.formatted())"))
        label.attributedText = text
    }
}

/// The button in a cover's corner: it puts an album on the Wantlist or takes it off, and plays one the library has.
final class DiscoverCornerButton: UIButton {

    nonisolated enum Job: Hashable {
        case want
        case wanted
        case play

        init(_ place: Discover.Place) {
            self = switch place {
            case .owned: .play
            case .wanted: .wanted
            case .part, .none: .want
            }
        }
    }

    static let side: CGFloat = 30
    private let disc = UIView()
    private let symbol = UIImageView()

    /// Whether it stands on the page itself and not on a cover, where it has to be seen over any picture.
    var standsOnPage = false {
        didSet { dress(animated: false) }
    }

    var job = Job.want {
        didSet { dress(animated: oldValue != job && window != nil) }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        disc.isUserInteractionEnabled = false
        disc.layer.cornerRadius = Self.side / 2
        disc.translatesAutoresizingMaskIntoConstraints = false
        symbol.contentMode = .center
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)
        symbol.translatesAutoresizingMaskIntoConstraints = false
        addSubview(disc)
        disc.addSubview(symbol)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 44),
            heightAnchor.constraint(equalToConstant: 44),
            disc.widthAnchor.constraint(equalToConstant: Self.side),
            disc.heightAnchor.constraint(equalToConstant: Self.side),
            disc.centerXAnchor.constraint(equalTo: centerXAnchor),
            disc.centerYAnchor.constraint(equalTo: centerYAnchor),
            symbol.centerXAnchor.constraint(equalTo: disc.centerXAnchor),
            symbol.centerYAnchor.constraint(equalTo: disc.centerYAnchor),
        ])
        dress(animated: false)
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { disc.midgarShowsPress(isHighlighted) }
    }

    private func dress(animated: Bool) {
        let image = switch job {
        case .want: UIImage(systemName: "plus")
        case .wanted: UIImage(systemName: "checkmark")
        case .play: UIImage(systemName: "play.fill")
        }
        let isWanted = job == .wanted
        if standsOnPage {
            disc.backgroundColor = isWanted ? .flaccyLabel : .flaccyTertiaryFill
            symbol.tintColor = isWanted ? .flaccyBackground : .flaccyLabel
        } else {
            disc.backgroundColor = isWanted ? .white : .black.withAlphaComponent(0.6)
            symbol.tintColor = isWanted ? .black : .white
        }
        if animated, let image, !UIAccessibility.isReduceMotionEnabled {
            symbol.setSymbolImage(image, contentTransition: .replace)
        } else {
            symbol.image = image
        }
    }
}
