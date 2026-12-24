import FlaccyCore
import MidgarUI
import UIKit

/// The album's songs: each with its length, half a minute to hear, and a tick on those the library has.
final class DiscoverTracksPart: DiscoverPart {

    private let rows = UIStackView()
    private let note = DiscoverPart.label(String(localized: "Previews provided courtesy of iTunes."), size: 12, strength: 0.5, style: .caption1)
    private var shown: [DiscoverAlbumModel.Line] = []
    /// Called with the place of a song the library has, to play it from there.
    var onOwned: ((Int) -> Void)?

    init() {
        super.init(.tracks)
        rows.axis = .vertical
        addArrangedSubview(rows)
        addArrangedSubview(note)
    }

    override func show(_ model: DiscoverAlbumModel) {
        super.show(model)
        isHidden = model.lines.isEmpty
        note.isHidden = model.clips.isEmpty
        if model.lines != shown {
            shown = model.lines
            fill()
        }
        followPreview()
    }

    private func fill() {
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let hasDiscs = Set(shown.map(\.song.disc)).count > 1
        var disc: Int?
        for (place, line) in shown.enumerated() {
            if hasDiscs, line.song.disc != disc {
                disc = line.song.disc
                let name = DiscoverPart.label(String(localized: "Disc \(line.song.disc)"), size: 13, weight: .semibold, strength: 0.6, style: .footnote)
                name.accessibilityTraits = .header
                if let above = rows.arrangedSubviews.last { rows.setCustomSpacing(16, after: above) }
                rows.addArrangedSubview(name)
            }
            let row = DiscoverSongRow(line, number: line.song.number > 0 ? line.song.number : place + 1)
            row.addAction(UIAction { [weak self] _ in self?.press(place) }, for: .touchUpInside)
            rows.addArrangedSubview(row)
        }
    }

    /// Plays a song from the library when it has it, and half a minute of it when it does not.
    private func press(_ place: Int) {
        let line = shown[place]
        if line.isOwned {
            onOwned?(place)
        } else if let clip = line.clip {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            PreviewPlayer.shared.toggle(key: clip.key, url: clip.url)
        }
    }

    /// Lights the song whose half minute is on.
    func followPreview() {
        let key = PreviewPlayer.shared.currentKey
        for case let row as DiscoverSongRow in rows.arrangedSubviews { row.isPlaying = key != nil && row.line.clip?.key == key }
    }
}

/// A song on an album's page.
private final class DiscoverSongRow: UIControl {

    let line: DiscoverAlbumModel.Line
    private let numberLabel = UILabel()
    private let mark = UIImageView()
    private let wash = UIView()

    var isPlaying = false {
        didSet {
            guard isPlaying != oldValue else { return }
            dress()
        }
    }

    init(_ line: DiscoverAlbumModel.Line, number: Int) {
        self.line = line
        super.init(frame: .zero)
        numberLabel.text = number.formatted()
        numberLabel.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .monospacedDigitSystemFont(ofSize: 15, weight: .regular), maximumPointSize: 24)
        numberLabel.textColor = .white.withAlphaComponent(0.5)
        numberLabel.textAlignment = .center
        numberLabel.adjustsFontSizeToFitWidth = true
        numberLabel.minimumScaleFactor = 0.6
        let title = DiscoverPart.label(line.song.title, size: 16, weight: .medium)
        let words = UIStackView(arrangedSubviews: [title])
        words.axis = .vertical
        words.spacing = 1
        if !line.under.isEmpty {
            let detail = DiscoverPart.label(line.under, size: 13, strength: 0.55, style: .footnote)
            detail.numberOfLines = 1
            words.addArrangedSubview(detail)
        }
        let length = DiscoverPart.label(line.song.seconds > 0 ? DiscoverCopy.clock(line.song.seconds) : "", size: 14, strength: 0.55, style: .footnote)
        length.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedDigitSystemFont(ofSize: 14, weight: .regular), maximumPointSize: 22)
        length.numberOfLines = 1
        mark.contentMode = .center
        mark.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        for view in [length, mark] {
            view.setContentHuggingPriority(.required, for: .horizontal)
            view.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        wash.backgroundColor = .white.withAlphaComponent(0.1)
        wash.layer.cornerRadius = 10
        wash.layer.cornerCurve = .continuous
        wash.alpha = 0
        let row = UIStackView(arrangedSubviews: [numberLabel, words, length, mark])
        row.spacing = 10
        row.alignment = .center
        for view in [wash, row] {
            view.isUserInteractionEnabled = false
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            numberLabel.widthAnchor.constraint(equalToConstant: 26), mark.widthAnchor.constraint(equalToConstant: 24),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
            row.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6), row.centerYAnchor.constraint(equalTo: centerYAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            wash.topAnchor.constraint(equalTo: topAnchor, constant: 1), wash.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            wash.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -8), wash.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 8),
        ])
        highlightsUnderPointer(cornerRadius: 10)
        dress()
        isAccessibilityElement = true
        isEnabled = line.isOwned || line.clip != nil
        accessibilityTraits = isEnabled ? .button : .staticText
        accessibilityLabel = [line.song.title, line.song.credit, length.text ?? "", line.isOwned ? DiscoverCopy.inYourLibrary : ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { wash.alpha = isHighlighted || isPlaying ? 1 : 0 }
    }

    private func dress() {
        mark.image = line.isOwned ? UIImage(systemName: "checkmark") : line.clip == nil ? nil : UIImage(systemName: isPlaying ? "stop.fill" : "play.fill")
        mark.tintColor = line.isOwned ? .systemGreen : .white.withAlphaComponent(isPlaying ? 1 : 0.6)
        wash.alpha = isPlaying ? 1 : 0
        accessibilityHint = line.isOwned ? nil : line.clip == nil ? nil : isPlaying ? String(localized: "Stop Preview") : String(localized: "Play Preview")
    }
}
