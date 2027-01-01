import FlaccyCore
import UIKit

extension LyricsViewController {

    /// A small button over the lines whose menu shifts the lyrics earlier or
    /// later when they run ahead of or behind the singing. The menu stays open
    /// between presses so a correction can be dialled in by ear, and the button
    /// carries the correction beside its clock while one is set.
    func makeTimingButton() -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "clock")
        config.imagePlacement = .leading
        config.imagePadding = 5
        config.baseForegroundColor = .white.withAlphaComponent(0.7)
        config.background.backgroundColor = .white.withAlphaComponent(0.12)
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 9, leading: 9, bottom: 9, trailing: 9)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFontMetrics(forTextStyle: .footnote)
                .scaledFont(for: .monospacedDigitSystemFont(ofSize: 13, weight: .semibold), maximumPointSize: 19)
            return attributes
        }
        let button = UIButton(configuration: config)
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = String(localized: "Lyrics timing")
        button.isHidden = true
        return button
    }

    /// The timing menu for the correction now in force: its first row names
    /// the correction, and the steps that cannot apply are disabled.
    func makeTimingMenu(offsetMs: Int) -> UIMenu {
        let status = UIAction(title: Self.offsetText(offsetMs), attributes: .disabled) { _ in }
        let earlier = UIAction(
            title: String(localized: "Show Lyrics Earlier"),
            image: UIImage(systemName: "minus.circle"),
            attributes: offsetMs <= -Self.offsetLimitMs ? [.keepsMenuPresented, .disabled] : .keepsMenuPresented
        ) { [weak self] _ in
            self?.nudgeOffset(by: -Self.offsetStepMs)
        }
        let later = UIAction(
            title: String(localized: "Show Lyrics Later"),
            image: UIImage(systemName: "plus.circle"),
            attributes: offsetMs >= Self.offsetLimitMs ? [.keepsMenuPresented, .disabled] : .keepsMenuPresented
        ) { [weak self] _ in
            self?.nudgeOffset(by: Self.offsetStepMs)
        }
        let reset = UIAction(
            title: String(localized: "Reset Timing"),
            image: UIImage(systemName: "arrow.counterclockwise"),
            attributes: offsetMs == 0 ? [.keepsMenuPresented, .disabled] : .keepsMenuPresented
        ) { [weak self] _ in
            self?.setOffset(0)
        }
        return UIMenu(title: String(localized: "Lyrics Timing"), children: [
            UIMenu(options: .displayInline, children: [status]),
            UIMenu(options: .displayInline, children: [earlier, later]),
            UIMenu(options: .displayInline, children: [reset]),
        ])
    }

    /// Shows `offsetMs` on the timing button and in its menu, the open menu
    /// included, since a menu keeps the rows it was built with.
    func refreshTimingControls(offsetMs: Int) {
        let menu = makeTimingMenu(offsetMs: offsetMs)
        timingButton.menu = menu
        timingButton.contextMenuInteraction?.updateVisibleMenu { _ in menu }
        timingButton.configuration?.title = offsetMs == 0 ? nil : Self.signedOffsetText(offsetMs)
        timingButton.configuration?.baseForegroundColor = .white.withAlphaComponent(offsetMs == 0 ? 0.7 : 0.95)
        timingButton.configuration?.background.backgroundColor = .white.withAlphaComponent(offsetMs == 0 ? 0.12 : 0.22)
        timingButton.accessibilityValue = Self.offsetText(offsetMs)
    }

    /// The row in the top corner holding the timing note chip and, right of it,
    /// the timing button. Hidden members collapse, so the button keeps its
    /// corner while the chip comes and goes. It stops growing with the
    /// reader's text size before it covers the first line.
    func makeTimingControls() -> UIStackView {
        let stack = UIStackView(arrangedSubviews: [meaningButton, shareButton, floatButton, timingNoteChip, timingButton])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 6
        stack.maximumContentSizeCategory = .extraExtraExtraLarge
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: host == nil ? -16 : -24),
        ])
        return stack
    }

    private func makeCornerButton(_ symbol: String, label: String, press: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: symbol)
        config.baseForegroundColor = .white.withAlphaComponent(0.7)
        config.background.backgroundColor = .white.withAlphaComponent(0.12)
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 9, leading: 9, bottom: 9, trailing: 9)
        let button = UIButton(configuration: config, primaryAction: UIAction { _ in press() })
        button.accessibilityLabel = label
        button.isHidden = true
        return button
    }

    /// Floats the words over other apps, or takes them down.
    func makeFloatButton() -> UIButton {
        makeCornerButton("pip.enter", label: String(localized: "Picture in Picture")) { [weak self] in
            self?.lineSelectionFeedback.impactOccurred()
            FloatingLyrics.shared.toggle()
        }
    }

    /// Offers to float the words of the playing song, when there are any to follow.
    @objc func refreshFloatButton() {
        floatButton.isHidden = !FloatingLyrics.isSupported || !isCurrentTrack || !document.hasSynced
        let isOn = FloatingLyrics.shared.isOn
        floatButton.configuration?.image = UIImage(systemName: isOn ? "pip.exit" : "pip.enter")
        floatButton.configuration?.background.backgroundColor = .white.withAlphaComponent(isOn ? 0.22 : 0.12)
        floatButton.accessibilityTraits = isOn ? [.button, .selected] : .button
    }

    /// Opens the Meaning sheet on the whole song.
    func makeMeaningButton() -> UIButton {
        makeCornerButton("text.book.closed", label: LyricsMeaningCopy.buttonTitle) { [weak self] in self?.presentMeaning(line: nil) }
    }

    /// Shows the Meaning button for a song with sung lines, and only where the model features work.
    func refreshMeaningButton() {
        meaningButton.isHidden = !FlaccyModelRegion.modelsAvailable || (lyrics.map { MeaningPrompt.sungLines($0.document).isEmpty } ?? true)
    }

    /// Opens the Meaning sheet on line `line`, or on the whole song.
    func presentMeaning(line: Int?) {
        guard FlaccyModelRegion.modelsAvailable, let lyrics, presentedViewController == nil else { return }
        lineSelectionFeedback.impactOccurred()
        LyricsMeaningViewController.present(
            song: MeaningSong(title: trackTitle, artist: artistName, album: albumName),
            document: lyrics.document, line: line, from: self)
    }

    /// Opens the lyric share sheet on the lines being sung.
    func makeShareButton() -> UIButton {
        makeCornerButton("square.and.arrow.up", label: LyricShareCopy.sheetTitle) { [weak self] in self?.presentLyricShare(line: nil) }
    }

    func presentLyricShare(line: Int?) {
        guard let lyrics, presentedViewController == nil else { return }
        guard let session = LyricShareSession.forCurrentTrack(lyrics: lyrics, line: line) else { return }
        lineSelectionFeedback.impactOccurred()
        LyricShareViewController.present(session, from: self)
    }

    /// A quiet pill beside the clock that names why the words are not filled
    /// in, and opens the longer reason.
    func makeTimingNoteChip() -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "info.circle")
        config.imagePlacement = .leading
        config.imagePadding = 5
        config.baseForegroundColor = .white.withAlphaComponent(0.7)
        config.background.backgroundColor = .white.withAlphaComponent(0.12)
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 9, leading: 12, bottom: 9, trailing: 12)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.scaled(.footnote, size: 13, weight: .semibold, maxSize: 19)
            return attributes
        }
        let button = TimingNoteChipButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            self?.presentTimingNote()
        })
        button.accessibilityHint = LyricsTimingNoteCopy.accessibilityHint
        button.isHidden = true
        return button
    }

    /// Computes the note once for the document just applied and shows or hides
    /// the chip to match.
    func showTimingNote(for document: LyricsDocument) {
        guard let kind = LyricsTimingNote.kind(for: document) else {
            hideTimingNote()
            return
        }
        timingNoteKind = kind
        timingNoteChip.configuration?.title = LyricsTimingNoteCopy.label(for: kind)
        timingNoteChip.isHidden = false
    }

    func hideTimingNote() {
        timingNoteKind = nil
        timingNoteChip.isHidden = true
        if presentedViewController is TimingNoteViewController {
            dismiss(animated: false)
        }
    }

    func presentTimingNote() {
        guard let kind = timingNoteKind, presentedViewController == nil else { return }
        lineSelectionFeedback.impactOccurred()
        let note = TimingNoteViewController(kind: kind)
        note.modalPresentationStyle = .popover
        if let popover = note.popoverPresentationController {
            popover.sourceView = timingNoteChip
            popover.sourceRect = timingNoteChip.bounds
            popover.permittedArrowDirections = .up
            popover.delegate = note
        }
        present(note, animated: true)
    }

    func nudgeOffset(by delta: Int) {
        setOffset((lyrics?.offsetMs ?? 0) + delta)
    }

    func setOffset(_ offsetMs: Int) {
        guard var lyrics else { return }
        let clamped = min(max(offsetMs, -Self.offsetLimitMs), Self.offsetLimitMs)
        lyrics.offsetMs = clamped
        self.lyrics = lyrics
        refreshTimingControls(offsetMs: clamped)
        LyricsService.shared.saveOffset(track: trackTitle, artist: artistName, offsetMs: clamped)
        lineSelectionFeedback.impactOccurred()
        needsLineRefresh = true
        syncDisplayLink()
    }

    /// "In sync", or how much earlier or later the lines are shown than their file says.
    static func offsetText(_ offsetMs: Int) -> String {
        guard offsetMs != 0 else { return String(localized: "In sync") }
        let amount = secondsText(abs(offsetMs), width: .abbreviated)
        return offsetMs > 0 ? String(localized: "Shown \(amount) later") : String(localized: "Shown \(amount) earlier")
    }

    /// The correction as a signed number of seconds, short enough for the button.
    static func signedOffsetText(_ offsetMs: Int) -> String {
        (offsetMs > 0 ? "+" : "\u{2212}") + secondsText(abs(offsetMs), width: .narrow)
    }

    /// `ms` as seconds to one decimal with the locale's unit at `width`.
    private static func secondsText(_ ms: Int, width: Measurement<UnitDuration>.FormatStyle.UnitWidth) -> String {
        Measurement(value: Double(ms) / 1000, unit: UnitDuration.seconds).formatted(
            .measurement(width: width, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1))))
    }
}
