import UIKit

/// Downloads the songs of the list or album it stands beside, and shows how far they have got.
///
/// A tap downloads what is missing. While songs are on their way, or once they are all here, a tap opens a menu to
/// pause, stop or remove them. It follows the queue by itself; its owner only says which songs it is about.
final class DownloadButton: UIButton {

    enum Style {
        /// Words and a symbol, for a row of chips.
        case chip
        /// The symbol alone, for a row of actions.
        case icon
    }

    /// Called when the button has something else to offer, `.nothing` included.
    var onChange: ((RemoteDownloadOffer) -> Void)?

    private let style: Style
    private weak var host: UIViewController?
    private let follower = RemoteDownloadFollower()
    private var offer: RemoteDownloadOffer { follower.offer }

    init(style: Style, host: UIViewController) {
        self.style = style
        self.host = host
        super.init(frame: .zero)
        configuration = Self.baseConfiguration(style)
        addAction(UIAction { [weak self] _ in self?.tapped() }, for: .touchUpInside)
        accessibilityIdentifier = "download"
        follower.onChange = { [weak self] offer in
            self?.draw()
            self?.onChange?(offer)
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in self.draw() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The songs the button is about; the ones stored in the library folder are left out by the caller.
    func follow(_ paths: [String]) {
        follower.follow(paths)
    }

    private func draw() {
        guard var next = configuration else { return }
        next.title = style == .chip ? offer.title : nil
        next.image = image
        configuration = next
        accessibilityLabel = offer.spokenLabel
        accessibilityValue = offer.spokenValue
        if case .download = offer {
            menu = nil
            showsMenuAsPrimaryAction = false
        } else if let host {
            menu = RemoteDownloadActions.menu(for: offer, paths: follower.paths, in: host)
            showsMenuAsPrimaryAction = true
        }
    }

    private var image: UIImage? {
        let side = pointSize
        guard let symbol = offer.symbol else {
            return offer.fraction.map { DownloadRing.image(fraction: $0, side: side + 3) }
        }
        return UIImage(
            systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: side, weight: .semibold)
        )
    }

    private var pointSize: CGFloat { style == .chip ? 12 : 17 }

    private func tapped() {
        guard case .download = offer, let host else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        RemoteDownloadActions.download(paths: follower.paths, from: host)
    }

    private static func baseConfiguration(_ style: Style) -> UIButton.Configuration {
        var config = UIButton.Configuration.plain()
        switch style {
        case .chip:
            config.imagePadding = 5
            config.baseForegroundColor = .flaccyLabel
            config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 14)
            config.titleLineBreakMode = .byTruncatingTail
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var outgoing = incoming
                outgoing.font = .scaled(.subheadline, size: 13, weight: .semibold).withTabularDigits
                return outgoing
            }
        case .icon:
            config.baseForegroundColor = .white
            config.contentInsets = .zero
        }
        return config
    }
}

private extension UIFont {

    /// The same font with digits of one width, so a count that runs does not make its button twitch.
    nonisolated var withTabularDigits: UIFont {
        let tabular = fontDescriptor.addingAttributes([.featureSettings: [[
            UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
            UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
        ]]])
        return UIFont(descriptor: tabular, size: 0)
    }
}
