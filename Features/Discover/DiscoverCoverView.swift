import FlaccyCore
import MidgarUI
import UIKit

/// A cover of Discover's: the colour it is mostly in until it comes, then the picture, decoded to the pixels it takes. An
/// album without one shows its name on a colour of its own.
final class DiscoverCoverView: UIView {

    private let picture = CoverImageView()
    /// The name of an album without a picture, made for the first one that has none.
    private var blank: DiscoverBlankCover?
    private var loading: Task<Void, Never>?
    private var shown: String?

    /// Called with the picture once it is there, for a page that takes its colours from it.
    var onPicture: ((UIImage) -> Void)?

    init(radius: CGFloat) {
        super.init(frame: .zero)
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.shapeAsCover(radius: radius)
        picture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(picture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The cover as it is on screen, for the page it opens to grow out of.
    var zoomCover: UIView? { window == nil ? nil : picture }

    var image: UIImage? { picture.image }

    /// Whether what is shown is all there will be: the picture, or the name of an album without one.
    var hasCome: Bool { picture.image != nil || blank?.isHidden == false }

    /// Shows the cover of `album` where it is `side` points wide. `meanwhile` stands in until it has come.
    func show(_ album: Discover.Album, side: CGFloat, meanwhile: UIImage? = nil) {
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : UITraitCollection.current.displayScale
        let pixels = Int((side * max(scale, 1)).rounded(.up))
        let wanted = album.art.isEmpty ? album.id : "\(album.art)@\(pixels)"
        guard wanted != shown else { return }
        loading?.cancel()
        loading = nil
        shown = wanted
        if album.art.isEmpty || blank != nil { showBlank(album, side: side) }
        if !album.art.isEmpty, let held = DiscoverCovers.shared.held(album.art, pixels: pixels) {
            take(UIImage(cgImage: held), at: wanted, fades: false)
            return
        }
        picture.backgroundColor = album.colour == 0 ? .flaccyFill : UIColor(cover: album.colour)
        picture.image = album.art.isEmpty ? nil : meanwhile
        guard !album.art.isEmpty else { return }
        loading = Task { [weak self] in
            guard let cover = await DiscoverCovers.shared.cover(album.art, pixels: pixels), !Task.isCancelled else { return }
            self?.take(UIImage(cgImage: cover), at: wanted, fades: meanwhile == nil)
        }
    }

    private func showBlank(_ album: Discover.Album, side: CGFloat) {
        blank?.isHidden = !album.art.isEmpty
        guard album.art.isEmpty else { return }
        let sheet = blank ?? DiscoverBlankCover(frame: picture.bounds)
        if blank == nil {
            sheet.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            picture.addSubview(sheet)
            blank = sheet
        }
        sheet.show(album, side: side)
    }

    private func take(_ cover: UIImage, at wanted: String, fades: Bool) {
        guard shown == wanted else { return }
        if fades { picture.fadeIn(cover) } else { picture.image = cover }
        onPicture?(cover)
    }

    /// Gives up a picture that is still on its way. One that is there stays until the next takes its place.
    func rest() {
        loading?.cancel()
        loading = nil
        if picture.image == nil { shown = nil }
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

/// What the critics gave an album out of 100, in a small dark capsule on its cover. Every number is drawn once and is a
/// picture from then on: a page of albums shows a few dozen of them hundreds of times.
final class DiscoverScoreBadge: UIImageView {

    private nonisolated struct Face: Hashable, Sendable {
        let score: Int
        let category: UIContentSizeCategory
        let scale: CGFloat
        let isReversed: Bool
    }

    private static var faces: [Face: UIImage] = [:]
    private var score = 0

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        contentMode = .center
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitDisplayScale.self]) { (badge: DiscoverScoreBadge, _) in badge.show(badge.score) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ score: Int) {
        self.score = score
        isHidden = score == 0
        guard score > 0 else { return }
        let face = Face(
            score: score, category: traitCollection.preferredContentSizeCategory, scale: max(traitCollection.displayScale, 1),
            isReversed: effectiveUserInterfaceLayoutDirection == .rightToLeft
        )
        let drawn = Self.faces[face] ?? Self.draw(face, Self.font(traitCollection), Self.star)
        Self.faces[face] = drawn
        if image !== drawn { image = drawn }
    }

    private static func font(_ traits: UITraitCollection) -> UIFont {
        UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .monospacedDigitSystemFont(ofSize: 12, weight: .bold), maximumPointSize: 17, compatibleWith: traits)
    }

    private static let star = UIImage(systemName: "star.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 8.5, weight: .bold))?
        .withTintColor(.systemYellow, renderingMode: .alwaysOriginal)

    /// Draws every score there is away from the main thread, before a page of albums needs them one by one.
    static func drawAhead(for view: UIView) {
        let traits = view.traitCollection
        let faces = (1...100).map { score in
            Face(score: score, category: traits.preferredContentSizeCategory, scale: max(traits.displayScale, 1), isReversed: view.effectiveUserInterfaceLayoutDirection == .rightToLeft)
        }.filter { Self.faces[$0] == nil }
        guard !faces.isEmpty else { return }
        let (font, star) = (font(traits), star)
        Task {
            let drawn = await drawn(faces, font, star)
            Self.faces.merge(drawn) { known, _ in known }
        }
    }

    @concurrent
    private nonisolated static func drawn(_ faces: [Face], _ font: UIFont, _ star: UIImage?) async -> [Face: UIImage] {
        Dictionary(uniqueKeysWithValues: faces.map { ($0, draw($0, font, star)) })
    }

    private nonisolated static func draw(_ face: Face, _ font: UIFont, _ symbol: UIImage?) -> UIImage {
        let number = NSAttributedString(string: face.score.formatted(), attributes: [.font: font, .foregroundColor: UIColor.white])
        let words = number.size()
        let star = CGSize(width: 9.5, height: 9)
        let gap: CGFloat = 3.5
        let size = CGSize(width: (12 + star.width + gap + words.width).rounded(.up), height: (6 + font.lineHeight).rounded(.up))
        let format = UIGraphicsImageRendererFormat()
        format.scale = face.scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIColor.black.withAlphaComponent(0.66).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 6).fill()
            let baseline = 3 + font.ascender
            symbol?.draw(in: CGRect(x: face.isReversed ? size.width - 6 - star.width : 6, y: baseline - star.height - 0.5, width: star.width, height: star.height))
            number.draw(at: CGPoint(x: face.isReversed ? 6 : 6 + star.width + gap, y: 3))
        }
    }
}

/// The button in a cover's corner: it puts an album on the Wantlist or takes it off, and plays one the library has.
final class DiscoverCornerButton: UIButton {

    nonisolated enum Job: Hashable {
        case want
        case wanted
        case held
        case play

        /// Whether it says how an album stands, which is drawn stronger than what can be done with it.
        var isAMark: Bool { self == .wanted || self == .held }

        init(_ place: Discover.Place) {
            self = switch place {
            case .owned: .play
            case .held: .held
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
        didSet { if oldValue != job { dress(animated: window != nil) } }
    }

    /// How large the part a finger may press is.
    static let reach: CGFloat = 44

    override var intrinsicContentSize: CGSize { CGSize(width: Self.reach, height: Self.reach) }

    override init(frame: CGRect) {
        super.init(frame: CGRect(x: frame.minX, y: frame.minY, width: Self.reach, height: Self.reach))
        for direction in [NSLayoutConstraint.Axis.horizontal, .vertical] {
            setContentHuggingPriority(.required, for: direction)
            setContentCompressionResistancePriority(.required, for: direction)
        }
        disc.isUserInteractionEnabled = false
        disc.layer.cornerRadius = Self.side / 2
        disc.frame = bounds.insetBy(dx: (Self.reach - Self.side) / 2, dy: (Self.reach - Self.side) / 2)
        symbol.contentMode = .center
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)
        symbol.frame = disc.bounds
        addSubview(disc)
        disc.addSubview(symbol)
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
        case .held: UIImage(systemName: DiscoverCopy.heldSymbol)
        case .play: UIImage(systemName: "play.fill")
        }
        let isMark = job.isAMark
        if standsOnPage {
            disc.backgroundColor = isMark ? .flaccyLabel : .flaccyTertiaryFill
            symbol.tintColor = isMark ? .flaccyBackground : .flaccyLabel
        } else {
            disc.backgroundColor = isMark ? .white : .black.withAlphaComponent(0.6)
            symbol.tintColor = isMark ? .black : .white
        }
        if animated, let image, !UIAccessibility.isReduceMotionEnabled {
            symbol.setSymbolImage(image, contentTransition: .replace)
        } else {
            symbol.image = image
        }
    }
}
