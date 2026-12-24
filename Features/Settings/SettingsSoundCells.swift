import FlaccyCore
import UIKit

/// The Sound page's card: the file, what Flaccy does to it and where it goes, as three stages
/// joined by a line, with the verdict in a coloured line beneath.
final class SignalPathCell: UITableViewCell {

    static let reuseID = "SignalPathCell"

    private let fileStage = Stage()
    private let flaccyStage = Stage()
    private let outputStage = Stage()
    private let verdictDot = UIView()
    private let verdictLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        accessibilityIdentifier = "settings.signalPath"

        verdictDot.layer.themedCornerRadius = 5
        verdictDot.translatesAutoresizingMaskIntoConstraints = false
        verdictLabel.font = .preferredFont(forTextStyle: .subheadline)
        verdictLabel.adjustsFontForContentSizeCategory = true
        verdictLabel.numberOfLines = 0
        let verdict = UIStackView(arrangedSubviews: [verdictDot, verdictLabel])
        verdict.spacing = 10
        verdict.alignment = .firstBaseline

        let divider = HairlineView(color: .flaccySeparator)

        let stack = UIStackView(arrangedSubviews: [
            fileStage, Self.connector(), flaccyStage, Self.connector(), outputStage, divider, verdict,
        ])
        stack.axis = .vertical
        stack.spacing = 4
        stack.setCustomSpacing(14, after: outputStage)
        stack.setCustomSpacing(12, after: divider)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14),
            verdictDot.widthAnchor.constraint(equalToConstant: 10),
            verdictDot.heightAnchor.constraint(equalToConstant: 10),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ path: SignalPathSummary) {
        fileStage.configure(
            symbol: "waveform", tint: .systemCyan, caption: String(localized: "File"),
            title: path.source, detail: path.sourceDetail
        )
        let untouched = path.isUntouched
        flaccyStage.configure(
            symbol: untouched ? "checkmark" : "slider.vertical.3", tint: untouched ? .systemGreen : .systemBlue,
            caption: "Flaccy", title: path.processing, detail: path.processingDetail
        )
        outputStage.configure(
            symbol: SignalPathSummary.symbolName(for: path.outputKind), tint: .systemIndigo, caption: String(localized: "Output"),
            title: path.output, detail: path.outputDetail
        )
        verdictDot.backgroundColor = Self.color(for: path.verdict)
        verdictLabel.text = SignalPathSummary.sentence(for: path.verdict)
        accessibilityElements = [fileStage, flaccyStage, outputStage, verdictLabel]
    }

    private static func color(for verdict: SignalPathVerdict) -> UIColor {
        switch verdict {
        case .idle: .flaccyTertiaryLabel
        case .untouched: .systemGreen
        case .shaped: .systemBlue
        case .reencodedForBluetooth: .systemOrange
        case .lossySource: .systemGray
        }
    }

    /// The short line joining two stages, centred under their icons.
    private static func connector() -> UIView {
        let holder = UIView()
        let line = UIView()
        line.backgroundColor = .flaccyTertiaryLabel
        line.layer.themedCornerRadius = 1
        line.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(line)
        NSLayoutConstraint.activate([
            holder.heightAnchor.constraint(equalToConstant: 12),
            line.widthAnchor.constraint(equalToConstant: 2),
            line.topAnchor.constraint(equalTo: holder.topAnchor),
            line.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            line.centerXAnchor.constraint(equalTo: holder.leadingAnchor, constant: SettingsViewController.RowIcon.side / 2),
        ])
        return holder
    }

    /// One stage of the path: an icon tile, a small caption and what the stage is doing.
    private final class Stage: UIView {
        private let icon = UIImageView()
        private let captionLabel = UILabel()
        private let titleLabel = UILabel()
        private let detailLabel = UILabel()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isAccessibilityElement = true
            captionLabel.font = .preferredFont(forTextStyle: .caption2).withSymbolicTraits(.traitBold)
            captionLabel.textColor = .flaccySecondaryLabel
            titleLabel.font = .preferredFont(forTextStyle: .headline)
            titleLabel.numberOfLines = 0
            detailLabel.font = .preferredFont(forTextStyle: .footnote)
            detailLabel.textColor = .flaccySecondaryLabel
            detailLabel.numberOfLines = 0
            for label in [captionLabel, titleLabel, detailLabel] { label.adjustsFontForContentSizeCategory = true }
            let labels = UIStackView(arrangedSubviews: [captionLabel, titleLabel, detailLabel])
            labels.axis = .vertical
            labels.spacing = 1
            let row = UIStackView(arrangedSubviews: [icon, labels])
            row.spacing = 12
            row.alignment = .top
            row.translatesAutoresizingMaskIntoConstraints = false
            addSubview(row)
            NSLayoutConstraint.activate([
                icon.widthAnchor.constraint(equalToConstant: SettingsViewController.RowIcon.side),
                icon.heightAnchor.constraint(equalToConstant: SettingsViewController.RowIcon.side),
                row.leadingAnchor.constraint(equalTo: leadingAnchor),
                row.trailingAnchor.constraint(equalTo: trailingAnchor),
                row.topAnchor.constraint(equalTo: topAnchor),
                row.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func configure(symbol: String, tint: UIColor, caption: String, title: String, detail: String?) {
            icon.image = SettingsViewController.RowIcon.image(systemName: symbol, tint: tint)
            captionLabel.text = caption.localizedUppercase
            titleLabel.text = title
            detailLabel.text = detail
            detailLabel.isHidden = detail == nil
            accessibilityLabel = caption
            accessibilityValue = [title, detail].compactMap { $0 }.joined(separator: ", ")
        }
    }
}

/// The top of the Library page: how much music there is, in which formats, and how much of it
/// is lossless and hi-res, drawn as numbers, a bar of formats and three tags.
final class LibraryOverviewCell: UITableViewCell {

    static let reuseID = "LibraryOverviewCell"

    private let numbers = UIStackView()
    private let bar = FormatBar()
    private let legend = UILabel()
    private let tags = WrappingRow(spacing: 8)
    private var overview: LibraryOverviewSummary?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        accessibilityIdentifier = "settings.libraryOverview"
        numbers.axis = .vertical
        numbers.spacing = 12
        legend.font = .preferredFont(forTextStyle: .footnote)
        legend.adjustsFontForContentSizeCategory = true
        legend.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [numbers, bar, legend, tags])
        stack.axis = .vertical
        stack.spacing = 12
        stack.setCustomSpacing(16, after: numbers)
        stack.setCustomSpacing(6, after: bar)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),
            bar.heightAnchor.constraint(equalToConstant: 10),
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (cell: Self, _) in
            cell.overview.map(cell.configure)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The tags know how many lines they take once they have been laid out, so that comes before the cell is measured.
    override func systemLayoutSizeFitting(
        _ targetSize: CGSize,
        withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
        verticalFittingPriority: UILayoutPriority
    ) -> CGSize {
        bounds.size.width = targetSize.width
        layoutIfNeeded()
        return super.systemLayoutSizeFitting(
            targetSize,
            withHorizontalFittingPriority: horizontalFittingPriority,
            verticalFittingPriority: verticalFittingPriority
        )
    }

    func configure(_ overview: LibraryOverviewSummary) {
        self.overview = overview
        let grouped = { (value: Int) in value.formatted(.number) }
        show(figures: [
            (grouped(overview.songs), String(localized: "Songs")),
            (grouped(overview.albums), String(localized: "Albums")),
            (grouped(overview.artists), String(localized: "Artists")),
            (grouped(overview.hours), String(localized: "Hours")),
        ])

        let shares = overview.formatShares
        bar.segments = shares.map { (fraction: $0.fraction, color: Self.color(for: $0.codec)) }
        bar.isHidden = shares.isEmpty
        legend.attributedText = Self.legend(for: shares)
        legend.isHidden = shares.isEmpty

        tags.show(Self.tags(for: overview))
        tags.isHidden = overview.songs == 0

        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Library overview")
        accessibilityValue = overview.accessibilitySummary
    }

    /// Stands the figures in one row, or two by two at the accessibility text sizes, where four words side by side ran
    /// into one.
    private func show(figures: [(value: String, caption: String)]) {
        numbers.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let perRow = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 2 : figures.count
        for start in stride(from: 0, to: figures.count, by: perRow) {
            let row = UIStackView(arrangedSubviews: figures[start..<min(start + perRow, figures.count)].map {
                Self.number($0.value, caption: $0.caption)
            })
            row.distribution = .fillEqually
            numbers.addArrangedSubview(row)
        }
    }

    private static func tags(for overview: LibraryOverviewSummary) -> [UIView] {
        guard overview.songs > 0 else { return [] }
        var tags = [Tag(overview.losslessText, color: QualityBadgeView.losslessDynamicTint)]
        if overview.hiRes > 0 {
            tags.append(Tag(String(localized: "\(overview.hiRes.formatted()) hi-res"), color: .systemPurple))
        }
        if overview.serverSongs > 0 {
            tags.append(Tag(String(localized: "\(overview.serverSongs) from servers"), color: .systemTeal))
        }
        if overview.musicBytes > 0 {
            tags.append(Tag(ByteCountFormatter.size(overview.musicBytes), color: .systemGray))
        }
        return tags
    }

    private static func number(_ value: String, caption: String) -> UIView {
        let valueLabel = UILabel()
        valueLabel.text = value
        valueLabel.font = UIFont.preferredFont(forTextStyle: .title2).withSymbolicTraits(.traitBold)
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.adjustsFontSizeToFitWidth = true
        valueLabel.minimumScaleFactor = 0.6
        valueLabel.textAlignment = .center
        let captionLabel = UILabel()
        captionLabel.text = caption.localizedUppercase
        captionLabel.font = .preferredFont(forTextStyle: .caption2)
        captionLabel.adjustsFontForContentSizeCategory = true
        captionLabel.textColor = .flaccySecondaryLabel
        captionLabel.textAlignment = .center
        captionLabel.adjustsFontSizeToFitWidth = true
        captionLabel.minimumScaleFactor = 0.5
        let stack = UIStackView(arrangedSubviews: [valueLabel, captionLabel])
        stack.axis = .vertical
        stack.spacing = 2
        return stack
    }

    private static func legend(for shares: [(codec: String, fraction: Double)]) -> NSAttributedString {
        let text = NSMutableAttributedString()
        for (index, share) in shares.enumerated() {
            if index > 0 { text.append(NSAttributedString(string: "   ")) }
            text.append(NSAttributedString(string: "● ", attributes: [.foregroundColor: color(for: share.codec)]))
            let percent = share.fraction.formatted(.percent.precision(.fractionLength(0)))
            text.append(NSAttributedString(string: "\(share.codec) \(percent)", attributes: [.foregroundColor: UIColor.flaccySecondaryLabel]))
        }
        return text
    }

    private static func color(for codec: String) -> UIColor {
        switch codec {
        case "FLAC": .systemCyan
        case "ALAC": .systemTeal
        case "WAV": .systemIndigo
        case "AIFF": .systemPurple
        case "MP3": .systemOrange
        case "AAC": .systemPink
        default: .systemGray
        }
    }

    /// A short fact on a pale capsule of its own colour.
    private final class Tag: UILabel {

        private static let padding = UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)

        init(_ text: String, color: UIColor) {
            super.init(frame: .zero)
            self.text = text
            font = .scaled(.caption1, weight: .bold)
            adjustsFontForContentSizeCategory = true
            adjustsFontSizeToFitWidth = true
            minimumScaleFactor = 0.7
            textColor = color.forWords
            textAlignment = .center
            backgroundColor = color.withAlphaComponent(0.16)
            layer.cornerCurve = .continuous
            clipsToBounds = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines numberOfLines: Int) -> CGRect {
            let text = super.textRect(forBounds: bounds.inset(by: Self.padding), limitedToNumberOfLines: numberOfLines)
            return CGRect(
                x: text.minX - Self.padding.left,
                y: text.minY - Self.padding.top,
                width: text.width + Self.padding.left + Self.padding.right,
                height: text.height + Self.padding.top + Self.padding.bottom
            )
        }

        override func drawText(in rect: CGRect) {
            super.drawText(in: rect.inset(by: Self.padding))
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            layer.cornerRadius = bounds.height / 2
        }
    }

    /// A rounded bar split into coloured segments by fraction.
    private final class FormatBar: UIView {
        var segments: [(fraction: Double, color: UIColor)] = [] {
            didSet { setNeedsLayout() }
        }
        private var segmentViews: [UIView] = []

        override init(frame: CGRect) {
            super.init(frame: frame)
            layer.cornerRadius = 5
            clipsToBounds = true
            backgroundColor = .flaccyTertiaryFill
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            segmentViews.forEach { $0.removeFromSuperview() }
            segmentViews = []
            var x: CGFloat = 0
            for segment in segments {
                let width = bounds.width * segment.fraction
                let view = UIView(frame: CGRect(x: x, y: 0, width: width, height: bounds.height))
                view.backgroundColor = segment.color
                addSubview(view)
                segmentViews.append(view)
                x += width
            }
        }
    }
}

private extension UIFont {
    func withSymbolicTraits(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont {
        guard let descriptor = fontDescriptor.withSymbolicTraits(traits) else { return self }
        return UIFont(descriptor: descriptor, size: 0)
    }
}
