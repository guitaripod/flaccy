import FlaccyCore
import MidgarUI
import UIKit

/// The card over the mini player while a preview is on, on every page: its cover, the song, how far it has come, and pause, the
/// next one and stop. A tap elsewhere goes to the album it is from, and a swipe down stops it.
final class PreviewCardView: UIView {

    static let maximumWidth: CGFloat = 420
    private static let radius: CGFloat = 20
    var onOpen: (() -> Void)?

    private let glass = LiquidGlass.view(cornerRadius: PreviewCardView.radius)
    private let cover = DiscoverCoverView(radius: 10)
    private let note = UIImageView(image: UIImage(systemName: "music.note"))
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let words = UIStackView()
    private let pause = UIButton(type: .system)
    private let skip = UIButton(type: .system)
    private let close = UIButton(type: .system)
    private let track = UIView()
    private let bar = CALayer()
    private var shown: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        accessibilityIdentifier = "preview.card"
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.14
        layer.shadowOffset = CGSize(width: 0, height: 4)
        layer.shadowRadius = 12
        dressWords()
        dressButtons()
        note.contentMode = .center
        note.tintColor = .flaccySecondaryLabel
        note.backgroundColor = .flaccyTertiaryFill
        note.clipsToBounds = true
        note.shapeAsCover(radius: 10)
        track.isUserInteractionEnabled = false
        track.clipsToBounds = true
        track.layer.cornerRadius = 1.5
        track.backgroundColor = .flaccyTertiaryFill
        track.layer.addSublayer(bar)
        bar.anchorPoint = .zero

        let buttons = UIStackView(arrangedSubviews: [pause, skip])
        buttons.semanticContentAttribute = .playback
        let row = UIStackView(arrangedSubviews: [cover, note, words, buttons, close])
        row.alignment = .center
        row.spacing = 10
        row.setCustomSpacing(4, after: words)
        row.setCustomSpacing(0, after: buttons)
        for view in [glass, row, track] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            track.topAnchor.constraint(equalTo: row.bottomAnchor, constant: 6),
            track.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.radius),
            track.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.radius),
            track.heightAnchor.constraint(equalToConstant: 3),
            track.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
        ] + [cover, note].flatMap { [$0.widthAnchor.constraint(equalToConstant: 44), $0.heightAnchor.constraint(equalToConstant: 44)] }
            + [pause, skip, close].flatMap { [$0.widthAnchor.constraint(equalToConstant: 44), $0.heightAnchor.constraint(equalToConstant: 44)] })
        accessibilityElements = [words, pause, skip, close]
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(stop))
        swipe.direction = .down
        addGestureRecognizer(swipe)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: Self, _) in view.showCover() }
    }

    private func dressWords() {
        titleLabel.font = .scaled(.subheadline, size: 15, weight: .semibold, maxSize: 26)
        artistLabel.font = .scaled(.footnote, size: 12, weight: .medium, maxSize: 21)
        artistLabel.textColor = .flaccySecondaryLabel
        for label in [titleLabel, artistLabel] {
            label.adjustsFontForContentSizeCategory = true
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
            words.addArrangedSubview(label)
        }
        words.axis = .vertical
        words.spacing = 1
        words.isAccessibilityElement = true
        words.accessibilityTraits = .button
    }

    private func dressButtons() {
        for (button, symbol, size, tint, name, identifier) in [
            (pause, "pause.fill", 19.0, UIColor.flaccyLabel, String(localized: "Pause Preview"), "preview.pause"),
            (skip, "forward.fill", 17, .flaccyLabel, String(localized: "Next track"), "preview.next"),
            (close, "xmark", 13, .flaccySecondaryLabel, String(localized: "Stop Preview"), "preview.stop"),
        ] {
            button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .bold)), for: .normal)
            button.tintColor = tint
            button.accessibilityLabel = name
            button.accessibilityIdentifier = identifier
            button.keepOwnWidth()
        }
        pause.addAction(UIAction { _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            PreviewPlayer.shared.obey(.toggle)
        }, for: .touchUpInside)
        skip.addAction(UIAction { _ in
            UISelectionFeedbackGenerator().selectionChanged()
            PreviewPlayer.shared.obey(.next)
        }, for: .touchUpInside)
        close.addAction(UIAction { [weak self] _ in self?.stop() }, for: .touchUpInside)
    }

    func show(_ clip: PreviewPlayer.Clip) {
        let previews = PreviewPlayer.shared
        if clip.key != shown {
            shown = clip.key
            titleLabel.text = clip.title
            artistLabel.text = [String(localized: "Preview"), clip.artist].filter { !$0.isEmpty }.joinedByDots()
            words.accessibilityLabel = [clip.title, artistLabel.text ?? ""].joinedByDots()
            if let album = clip.album { cover.show(album, side: 44) }
            showCover()
        }
        let isPlaying = previews.isPlaying
        pause.setImage(
            UIImage(systemName: isPlaying ? "pause.fill" : "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .bold)), for: .normal
        )
        pause.accessibilityLabel = isPlaying ? String(localized: "Pause Preview") : String(localized: "Play Preview")
        skip.isEnabled = previews.hasNext
        followProgress()
    }

    /// At the largest text sizes the cover steps aside, so the song keeps the row beside the buttons.
    private func showCover() {
        let isLarge = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let hasCover = PreviewPlayer.shared.current?.album != nil
        cover.isHidden = isLarge || !hasCover
        note.isHidden = isLarge || hasCover
    }

    /// Moves the line under the song to where the clip is, gliding between two reports while it plays.
    func followProgress() {
        let previews = PreviewPlayer.shared
        let width = track.bounds.width * previews.progress
        CATransaction.begin()
        CATransaction.setDisableActions(!previews.isPlaying || width < bar.bounds.width)
        CATransaction.setAnimationDuration(0.25)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        bar.bounds = CGRect(x: 0, y: 0, width: width, height: track.bounds.height)
        bar.backgroundColor = tintColor.cgColor
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        followProgress()
    }

    @objc private func tapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onOpen?()
    }

    @objc private func stop() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        PreviewPlayer.shared.stop()
    }

    override func accessibilityPerformEscape() -> Bool {
        stop()
        return true
    }
}
