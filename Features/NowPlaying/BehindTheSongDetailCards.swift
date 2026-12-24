import FlaccyCore
import UIKit

/// How the song reaches the person, in three stops joined by a line: the file, what Flaccy does to it, and where it
/// goes, under the one-sentence verdict the Sound settings give.
final class BehindTheSongSoundCard: BehindTheSongCardView {

    private let verdict = BehindTheSongCardView.label(size: 17, weight: .semibold, style: .headline)
    private let stops = UIStackView()
    var onOpen: (() -> Void)?

    init() {
        super.init(card: .sound)
        stops.axis = .vertical
        stops.spacing = 0
        content.addArrangedSubview(verdict)
        content.addArrangedSubview(stops)
        content.setCustomSpacing(14, after: verdict)
        setFooter(EqualizerCopy.title) { [weak self] in self?.onOpen?() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(_ path: SignalPathSummary) {
        verdict.text = SignalPathSummary.sentence(for: path.verdict)
        stops.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let rows: [(String, String, String?, Bool)] = [
            ("waveform", path.source, path.sourceDetail, false),
            (path.isUntouched ? "checkmark.seal" : "slider.vertical.3", path.processing, path.processingDetail, false),
            (SignalPathSummary.symbolName(for: path.outputKind), path.output, path.outputDetail, true),
        ]
        for (symbol, title, detail, last) in rows {
            stops.addArrangedSubview(stop(symbol: symbol, title: title, detail: detail, last: last))
        }
        accessibilityLabel = ([verdict.text] + rows.map { [$0.1, $0.2].compactMap { $0 }.joined(separator: ", ") })
            .compactMap { $0 }.joined(separator: ". ")
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    override func accessibilityActivate() -> Bool {
        onOpen?()
        return true
    }

    private func stop(symbol: String, title: String, detail: String?, last: Bool) -> UIView {
        let icon = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)))
        icon.tintColor = accent
        icon.contentMode = .center
        icon.backgroundColor = UIColor.white.withAlphaComponent(0.1)
        icon.layer.cornerRadius = 17
        icon.translatesAutoresizingMaskIntoConstraints = false

        let line = UIView()
        line.backgroundColor = UIColor.white.withAlphaComponent(0.18)
        line.translatesAutoresizingMaskIntoConstraints = false
        line.isHidden = last

        let titleLabel = Self.label(size: 16, weight: .semibold, style: .callout)
        titleLabel.text = title
        let detailLabel = Self.label(size: 14, weight: .regular, alpha: 0.6, style: .footnote)
        detailLabel.text = detail
        detailLabel.isHidden = detail == nil
        let texts = UIStackView(arrangedSubviews: [titleLabel, detailLabel])
        texts.axis = .vertical
        texts.spacing = 2
        texts.translatesAutoresizingMaskIntoConstraints = false

        let row = UIView()
        row.addSubview(line)
        row.addSubview(icon)
        row.addSubview(texts)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            icon.topAnchor.constraint(equalTo: row.topAnchor),
            icon.widthAnchor.constraint(equalToConstant: 34),
            icon.heightAnchor.constraint(equalToConstant: 34),
            line.centerXAnchor.constraint(equalTo: icon.centerXAnchor),
            line.topAnchor.constraint(equalTo: icon.bottomAnchor),
            line.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            line.widthAnchor.constraint(equalToConstant: 2),
            texts.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            texts.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            texts.topAnchor.constraint(equalTo: row.topAnchor, constant: 6),
            texts.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor, constant: last ? 0 : -14),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: last ? 34 : 52),
        ])
        return row
    }

    override func accentDidChange() {
        for row in stops.arrangedSubviews {
            for case let icon as UIImageView in row.subviews { icon.tintColor = accent }
        }
    }
}

/// The artist: their picture and who they are, where they stand in the person's listening and library, the opening
/// of their Wikipedia article, and the way to their page.
final class BehindTheSongArtistCard: BehindTheSongCardView {

    private let portrait = CoverImageView()
    private let name = BehindTheSongCardView.label(size: 22, weight: .bold, style: .title2, lines: 2)
    private let eyebrow = BehindTheSongCardView.label(size: 12, weight: .bold, alpha: 0.6, style: .caption1)
    private let life = BehindTheSongCardView.label(size: 14, weight: .medium, alpha: 0.7, style: .footnote)
    private let standing = BehindTheSongCardView.label(size: 16, weight: .semibold, style: .callout)
    private let library = BehindTheSongCardView.label(size: 14, weight: .medium, alpha: 0.6, style: .footnote)
    private let story = BehindTheSongCardView.label(size: 15, weight: .regular, alpha: 0.85, style: .subheadline, lines: 6)
    private var imageTask: Task<Void, Never>?
    private var shownArtist: String?
    var onOpen: (() -> Void)?

    init() {
        super.init(card: .artist)
        portrait.contentMode = .scaleAspectFill
        portrait.clipsToBounds = true
        portrait.layer.cornerRadius = 32
        portrait.backgroundColor = UIColor.white.withAlphaComponent(0.1)
        portrait.tintColor = UIColor.white.withAlphaComponent(0.5)
        portrait.image = UIImage(systemName: "music.microphone", withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold))
        portrait.contentMode = .center
        portrait.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            portrait.widthAnchor.constraint(equalToConstant: 64),
            portrait.heightAnchor.constraint(equalToConstant: 64),
        ])
        let names = UIStackView(arrangedSubviews: [eyebrow, name, life])
        names.axis = .vertical
        names.spacing = 2
        let top = UIStackView(arrangedSubviews: [portrait, names])
        top.spacing = 14
        top.alignment = .center
        content.addArrangedSubview(top)
        content.addArrangedSubview(standing)
        content.addArrangedSubview(library)
        content.addArrangedSubview(story)
        content.setCustomSpacing(14, after: top)
        content.setCustomSpacing(2, after: standing)
        content.setCustomSpacing(12, after: library)
        setFooter(BehindTheSongCopy.openArtist) { [weak self] in self?.onOpen?() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(_ notes: BehindTheSongArtist) {
        name.text = notes.name
        eyebrow.text = notes.eyebrow?.localizedUppercase
        eyebrow.isHidden = notes.eyebrow == nil
        life.text = notes.lifeLine
        life.isHidden = notes.lifeLine == nil
        standing.text = BehindTheSongCopy.artistStanding(notes)
        standing.isHidden = standing.text == nil
        library.text = BehindTheSongCopy.artistLibrary(notes)
        library.isHidden = library.text == nil
        story.text = notes.story
        story.isHidden = notes.story == nil
        loadPortrait(of: notes.name)
    }

    private func loadPortrait(of artist: String) {
        guard artist != shownArtist else { return }
        shownArtist = artist
        imageTask?.cancel()
        portrait.image = UIImage(systemName: "music.microphone", withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold))
        portrait.contentMode = .center
        imageTask = Task { [weak self] in
            let image = await ArtistImageService.shared.image(for: artist)
            guard let self, !Task.isCancelled, self.shownArtist == artist, let image else { return }
            self.portrait.contentMode = .scaleAspectFill
            UIView.transition(with: self.portrait, duration: 0.25, options: .transitionCrossDissolve) {
                self.portrait.image = image
            }
        }
    }
}

/// The song's facts as the library has them, each as a quiet name over its value, and the way into Get Info.
final class BehindTheSongCreditsCard: BehindTheSongCardView {

    var onOpen: (() -> Void)?

    init() {
        super.init(card: .credits)
        content.spacing = 12
        setFooter(BehindTheSongCopy.getInfo) { [weak self] in self?.onOpen?() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(_ credits: [CreditLine]) {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for line in credits {
            let role = Self.label(size: 13, weight: .semibold, alpha: 0.55, style: .footnote)
            role.text = BehindTheSongCopy.role(line.role)
            let value = Self.label(size: 17, weight: .semibold, style: .body)
            value.text = BehindTheSongCopy.value(line.value)
            let pair = UIStackView(arrangedSubviews: [role, value])
            pair.axis = .vertical
            pair.spacing = 1
            pair.isAccessibilityElement = true
            pair.accessibilityLabel = "\(role.text ?? ""), \(value.text ?? "")"
            content.addArrangedSubview(pair)
        }
    }
}

/// What plays after this song: the next few, each a tap away, and the rest of the queue counted.
final class BehindTheSongUpNextCard: BehindTheSongCardView {

    var onPlay: ((Int) -> Void)?
    var onOpen: (() -> Void)?
    private let more = BehindTheSongCardView.label(size: 14, weight: .medium, alpha: 0.6, style: .footnote)

    init() {
        super.init(card: .upNext)
        content.spacing = 4
        setFooter(BehindTheSongCopy.openQueue) { [weak self] in self?.onOpen?() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(_ tracks: [Track], total: Int) {
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (offset, track) in tracks.enumerated() {
            content.addArrangedSubview(row(for: track, offset: offset))
        }
        let rest = total - tracks.count
        more.text = rest > 0 ? BehindTheSongCopy.moreInQueue(rest) : nil
        if rest > 0 { content.addArrangedSubview(more) }
    }

    private func row(for track: Track, offset: Int) -> UIView {
        let art = UIImageView(image: track.artwork ?? AlbumArtworkCache.shared.thumbnail(forAlbum: track.albumTitle, artist: track.artist))
        if art.image == nil {
            AlbumArtworkCache.shared.loadThumbnail(forAlbum: track.albumTitle, artist: track.artist) { [weak art] image in
                guard let art, art.image == nil else { return }
                art.image = image
            }
        }
        art.contentMode = .scaleAspectFill
        art.clipsToBounds = true
        art.layer.cornerRadius = 8
        art.layer.cornerCurve = .continuous
        art.backgroundColor = UIColor.white.withAlphaComponent(0.1)
        art.translatesAutoresizingMaskIntoConstraints = false
        let title = Self.label(size: 16, weight: .semibold, style: .callout, lines: 1)
        title.text = track.title
        let artist = Self.label(size: 14, weight: .regular, alpha: 0.6, style: .footnote, lines: 1)
        artist.text = BehindTheSongCopy.upNextLine(track)
        let texts = UIStackView(arrangedSubviews: [title, artist])
        texts.axis = .vertical
        texts.spacing = 1
        let stack = UIStackView(arrangedSubviews: [art, texts])
        stack.spacing = 12
        stack.alignment = .center
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false

        let control = UIControl()
        control.addSubview(stack)
        NSLayoutConstraint.activate([
            art.widthAnchor.constraint(equalToConstant: 44),
            art.heightAnchor.constraint(equalToConstant: 44),
            stack.topAnchor.constraint(equalTo: control.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: control.bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: control.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: control.trailingAnchor),
        ])
        control.isAccessibilityElement = true
        control.accessibilityTraits = .button
        control.accessibilityLabel = "\(track.title), \(track.artist)"
        control.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.onPlay?(offset)
        }, for: .touchUpInside)
        control.addAction(UIAction { [weak control] _ in control?.alpha = 0.5 }, for: [.touchDown, .touchDragEnter])
        control.addAction(UIAction { [weak control] _ in
            UIView.animate(withDuration: 0.2) { control?.alpha = 1 }
        }, for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        return control
    }
}
