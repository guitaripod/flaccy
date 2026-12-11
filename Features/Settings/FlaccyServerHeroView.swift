import UIKit

/// The top of a Flaccy Server's screen: the server's name and address on an ambient gradient of its own, how sync is
/// going, and the songs, covers and lyrics the server holds for every device, with one line on what it is doing for them.
final class FlaccyServerHeroView: UIView {

    private let backdrop = AmbientPaletteBackdropView()
    private let nameLabel = UILabel()
    private let addressLabel = UILabel()
    private let statusLabel = UILabel()
    private let lastSyncedLabel = UILabel()
    private let songsColumn = StatColumn()
    private let coversColumn = StatColumn()
    private let lyricsColumn = StatColumn()
    private let lookupsLabel = UILabel()
    private var paletteSeed = ""
    private let roundedBottom = CAShapeLayer()
    private lazy var backdropTop = backdrop.topAnchor.constraint(equalTo: topAnchor)

    /// How far the gradient reaches above the hero: under the navigation bar and the status bar, and into the space a
    /// pull to refresh opens, so the top of the screen is the server's colour rather than a band of background.
    var topBleed: CGFloat = 0 {
        didSet {
            guard abs(topBleed - oldValue) > 0.25 else { return }
            backdropTop.constant = -topBleed
            setNeedsLayout()
        }
    }

    /// Where the server's name ends, in the hero's coordinates: once it scrolls under the navigation bar the bar shows
    /// the name instead.
    var nameBottom: CGFloat {
        nameLabel.convert(nameLabel.bounds, to: self).maxY
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth]
        layer.mask = roundedBottom
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdrop)
        let content = makeContent()
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            backdropTop,
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let shape = CGRect(x: 0, y: -topBleed, width: bounds.width, height: bounds.height + topBleed)
        roundedBottom.path = UIBezierPath(
            roundedRect: shape, byRoundingCorners: [.bottomLeft, .bottomRight], cornerRadii: CGSize(width: 30, height: 30)
        ).cgPath
        CATransaction.commit()
    }

    /// Shows the model as it is now. The gradient follows the server's name, so each server keeps its own colours.
    func apply(_ model: FlaccyServerDetailViewModel) {
        if paletteSeed != model.name {
            paletteSeed = model.name
            backdrop.apply(ArtworkPaletteExtractor.fallbackPalette(seed: "server:" + model.name), animated: false)
        }
        nameLabel.text = model.name
        addressLabel.text = model.address
        statusLabel.text = model.statusLine
        lastSyncedLabel.text = model.lastSyncedLine
        lastSyncedLabel.isHidden = model.lastSyncedLine == nil
        songsColumn.setValue(FlaccyServerDetailViewModel.grouped(model.songCount))
        coversColumn.setValue(model.coversValue)
        lyricsColumn.setValue(model.lyricsValue)
        lookupsLabel.text = model.lookupsLine
        lookupsLabel.isHidden = model.lookupsLine == nil
    }

    private func makeContent() -> UIView {
        let stack = UIStackView(arrangedSubviews: [makeIdentityRow(), makeStatus(), makeStatsStrip(), lookupsLabel])
        stack.axis = .vertical
        stack.spacing = 20
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 24, leading: 22, bottom: 24, trailing: 22)
        lookupsLabel.font = .scaled(.footnote, size: 13, weight: .medium, maxSize: 19)
        lookupsLabel.textColor = UIColor.white.withAlphaComponent(0.72)
        lookupsLabel.numberOfLines = 0
        lookupsLabel.textAlignment = .center
        lookupsLabel.adjustsFontForContentSizeCategory = true
        lookupsLabel.accessibilityIdentifier = "flaccyServer.lookups"
        return stack
    }

    private func makeIdentityRow() -> UIView {
        let glyph = UIImageView(image: Self.serverGlyph())
        glyph.setContentHuggingPriority(.required, for: .horizontal)
        glyph.isAccessibilityElement = false

        nameLabel.font = .scaled(.title1, size: 26, weight: .heavy, maxSize: 34)
        nameLabel.textColor = .white
        nameLabel.numberOfLines = 2
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.accessibilityTraits = .header

        addressLabel.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .medium)
        addressLabel.textColor = UIColor.white.withAlphaComponent(0.62)
        addressLabel.adjustsFontForContentSizeCategory = true
        addressLabel.lineBreakMode = .byTruncatingMiddle

        let labels = UIStackView(arrangedSubviews: [nameLabel, addressLabel])
        labels.axis = .vertical
        labels.spacing = 2

        let row = UIStackView(arrangedSubviews: [glyph, labels])
        row.axis = .horizontal
        row.spacing = 14
        row.alignment = .center
        return row
    }

    private func makeStatus() -> UIView {
        statusLabel.font = .scaled(.subheadline, size: 15, weight: .semibold, maxSize: 22)
        statusLabel.textColor = .white
        statusLabel.numberOfLines = 0
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.accessibilityTraits = [.staticText, .updatesFrequently]
        statusLabel.accessibilityIdentifier = "flaccyServer.status"

        lastSyncedLabel.font = .scaled(.footnote, size: 13, weight: .regular, maxSize: 19)
        lastSyncedLabel.textColor = UIColor.white.withAlphaComponent(0.62)
        lastSyncedLabel.adjustsFontForContentSizeCategory = true
        lastSyncedLabel.accessibilityIdentifier = "flaccyServer.lastSynced"

        let labels = UIStackView(arrangedSubviews: [statusLabel, lastSyncedLabel])
        labels.axis = .vertical
        labels.spacing = 2

        let card = UIView()
        card.backgroundColor = UIColor.white.withAlphaComponent(0.1)
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor
        labels.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(labels)
        NSLayoutConstraint.activate([
            labels.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            labels.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            labels.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            labels.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
        ])
        return card
    }

    private func makeStatsStrip() -> UIView {
        songsColumn.configure(caption: String(localized: "Songs"))
        coversColumn.configure(caption: String(localized: "Covers"))
        lyricsColumn.configure(caption: String(localized: "Lyrics"))
        let strip = UIStackView(arrangedSubviews: [songsColumn, Self.divider(), coversColumn, Self.divider(), lyricsColumn])
        strip.axis = .horizontal
        strip.alignment = .center
        NSLayoutConstraint.activate([
            coversColumn.widthAnchor.constraint(equalTo: songsColumn.widthAnchor),
            lyricsColumn.widthAnchor.constraint(equalTo: songsColumn.widthAnchor),
        ])
        return strip
    }

    private static func divider() -> UIView {
        let container = UIView()
        container.setContentHuggingPriority(.required, for: .horizontal)
        let line = UIView()
        line.backgroundColor = UIColor.white.withAlphaComponent(0.14)
        line.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(line)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: 1),
            line.widthAnchor.constraint(equalToConstant: 1),
            line.topAnchor.constraint(equalTo: container.topAnchor, constant: 6),
            line.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -6),
            line.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
        ])
        return container
    }

    /// A server rack on the gradient of Flaccy's own mark, so the server reads as part of the app. `side` is the
    /// square's edge in points; the corner and the rack grow with it.
    static func serverGlyph(side: CGFloat = 56) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            let rect = CGRect(x: 0, y: 0, width: side, height: side)
            UIBezierPath(roundedRect: rect, cornerRadius: side * 15 / 56).addClip()
            let colors = [QualityBadgeView.losslessTint.cgColor, UIColor.systemIndigo.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: side, y: side), options: [])
            }
            let config = UIImage.SymbolConfiguration(pointSize: side * 24 / 56, weight: .bold)
            guard let glyph = UIImage(systemName: "server.rack", withConfiguration: config)?
                .withTintColor(.white, renderingMode: .alwaysOriginal) else { return }
            glyph.draw(in: CGRect(
                x: (side - glyph.size.width) / 2, y: (side - glyph.size.height) / 2,
                width: glyph.size.width, height: glyph.size.height
            ))
        }
    }
}
