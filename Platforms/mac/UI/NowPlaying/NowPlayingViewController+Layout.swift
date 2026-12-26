import AppKit
import MidgarCore
import AVFoundation
import AVKit
import Combine

extension NowPlayingViewController {

    override func loadView() {
        let root = AppearanceReactiveView()
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.cgColor

        backdrop.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(backdrop)

        scrim.locations = [0, 0.5, 1]
        let scrimView = NSView()
        scrimView.wantsLayer = true
        scrimView.layer?.addSublayer(scrim)
        scrimView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrimView)
        root.onAppearanceChange = { [weak self] in self?.applyBackdropTone() }

        let center = buildCenterColumn()
        buildOpenColumn(lyricsColumn, hosting: lyricsPanel)
        buildOpenColumn(queueColumn, hosting: queuePanel)
        buildColumn(notesColumn, hosting: notesPanel, title: BehindTheSongCopy.sectionTitle)
        lyricsColumn.isHidden = !lyricsShown
        queueColumn.isHidden = !queueShown
        notesColumn.isHidden = !notesShown

        stage = PlayerColumnsView(parts: .init(lyrics: lyricsColumn, cover: center, notes: notesColumn, queue: queueColumn))
        stage.wantsLayer = true
        stage.translatesAutoresizingMaskIntoConstraints = false
        syncStage()
        root.addSubview(stage)

        let header = buildHeader()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.wantsLayer = true
        root.addSubview(header)
        headerView = header

        let dock = buildTransportDock()
        dock.translatesAutoresizingMaskIntoConstraints = false
        dock.wantsLayer = true
        root.addSubview(dock)
        dockView = dock
        stage.footRoom = Self.dockHeight + Self.dockFoot + Self.dockGap
        lyricsPanel.setFoot(rest: stage.footRoom, showing: stage.footRoom, animated: false)
        queuePanel.setFoot(rest: stage.footRoom, showing: stage.footRoom, animated: false)

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: root.topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            backdrop.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scrimView.topAnchor.constraint(equalTo: root.topAnchor),
            scrimView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrimView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrimView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            header.heightAnchor.constraint(equalToConstant: 36),

            stage.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            stage.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 32),
            stage.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -32),
            stage.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            dock.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            dock.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -Self.dockFoot),
            dock.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -64),
            dock.widthAnchor.constraint(lessThanOrEqualToConstant: 920),
            dock.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -64).with(priority: .defaultHigh),
        ])

        view = root
        scrimViewRef = scrimView
        applyBackdropTone()
    }

    /// The immersive readability scrim over the album-art field: a black veil in
    /// dark mode, a light veil in light mode so the whole surface follows the
    /// system appearance (mirrors the Linux Now Playing).
    func applyBackdropTone() {
        let dark = view.effectiveAppearance.isDark
        let base: NSColor = dark ? .black : .white
        let alphas: [CGFloat] = dark ? [0.62, 0.34, 0.68] : [0.4, 0.15, 0.4]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scrim.colors = alphas.map { base.withAlphaComponent($0).cgColor }
        CATransaction.commit()
    }

    func buildHeader() -> NSView {
        let closeButton = TransportButton(
            symbolName: "chevron.down", pointSize: 14, accessibilityLabel: String(localized: "Close Now Playing"),
            target: self, action: #selector(closeTapped)
        )

        lyricsCapsule = CapsuleButton(symbolName: "quote.bubble", title: String(localized: "Lyrics")) { [weak self] _ in
            self?.togglePanel(.lyrics)
        }
        queueCapsule = CapsuleButton(symbolName: "list.bullet", title: String(localized: "Up Next")) { [weak self] _ in
            self?.togglePanel(.queue)
        }
        notesCapsule = CapsuleButton(symbolName: "text.below.photo", title: BehindTheSongCopy.sectionTitle) { [weak self] _ in
            self?.togglePanel(.notes)
        }
        notesCapsule.setAccessibilityIdentifier("nowplaying.behindTheSong")
        swapCapsule = TransportButton(
            symbolName: "arrow.left.arrow.right", pointSize: 12,
            accessibilityLabel: String(localized: "Swap panel sides"),
            target: self, action: #selector(swapPanelSides)
        )
        swapCapsule.isHidden = !(lyricsShown && (queueShown || notesShown))

        let toggles = NSStackView(views: [lyricsCapsule, notesCapsule, queueCapsule, swapCapsule])
        toggles.orientation = .horizontal
        toggles.spacing = 8
        return NowPlayingHeaderView(close: closeButton, panels: toggles, actions: buildActionCapsules())
    }

    func buildTransportDock() -> NSView {
        buildTransportButtons()
        configureScrubber()
        scrubber.style = .prominent

        let timeline = NSStackView(views: [elapsedLabel, scrubber, remainingLabel])
        timeline.orientation = .horizontal
        timeline.spacing = 14
        timeline.alignment = .centerY
        timeline.distribution = .fill
        timeline.keepPlaybackOrder()

        let transportRow = NSStackView(views: [
            shuffleButton, backFifteenButton, previousButton, playPauseButton,
            nextButton, forwardFifteenButton, repeatButton,
        ])
        transportRow.orientation = .horizontal
        transportRow.spacing = 14
        transportRow.alignment = .centerY
        transportRow.setCustomSpacing(28, after: shuffleButton)
        transportRow.setCustomSpacing(28, after: forwardFifteenButton)
        transportRow.keepPlaybackOrder()

        let volumeRow = buildVolumeRow()
        let pad = NSView()
        for part in [timeline, transportRow, volumeRow] {
            part.translatesAutoresizingMaskIntoConstraints = false
            pad.addSubview(part)
        }
        NSLayoutConstraint.activate([
            timeline.topAnchor.constraint(equalTo: pad.topAnchor, constant: 12),
            timeline.leadingAnchor.constraint(equalTo: pad.leadingAnchor, constant: 22),
            timeline.trailingAnchor.constraint(equalTo: pad.trailingAnchor, constant: -22),
            scrubber.widthAnchor.constraint(greaterThanOrEqualToConstant: 280),
            scrubber.heightAnchor.constraint(equalToConstant: 26),
            transportRow.centerXAnchor.constraint(equalTo: pad.centerXAnchor),
            transportRow.bottomAnchor.constraint(equalTo: pad.bottomAnchor, constant: -8),
            volumeRow.centerYAnchor.constraint(equalTo: transportRow.centerYAnchor),
            volumeRow.trailingAnchor.constraint(equalTo: pad.trailingAnchor, constant: -26),
            volumeRow.leadingAnchor.constraint(greaterThanOrEqualTo: transportRow.trailingAnchor, constant: 12),
        ])

        let glass = MacLiquidGlass.surface(hosting: pad, cornerRadius: 28)
        glass.translatesAutoresizingMaskIntoConstraints = false

        let dock = NSView()
        dock.translatesAutoresizingMaskIntoConstraints = false
        dock.addSubview(glass)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: dock.topAnchor),
            glass.leadingAnchor.constraint(equalTo: dock.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: dock.trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: dock.bottomAnchor),
            dock.heightAnchor.constraint(equalToConstant: Self.dockHeight),
        ])
        return dock
    }

    /// The controls stand in two rows: the timeline over the transport, with the volume at the transport's end.
    static let dockHeight: CGFloat = 108
    /// The room under the controls, and between them and what stands over them.
    static let dockFoot: CGFloat = 18
    static let dockGap: CGFloat = 14

    func buildVolumeRow() -> NSView {
        volumeButton = TransportButton(
            symbolName: "speaker.wave.2.fill", pointSize: 13,
            accessibilityLabel: String(localized: "Mute"), target: self, action: #selector(toggleMute)
        )
        volumeButton.widthAnchor.constraint(equalToConstant: 30).isActive = true
        volumeButton.heightAnchor.constraint(equalToConstant: 30).isActive = true

        volumeSlider.minValue = 0
        volumeSlider.maxValue = 1
        volumeSlider.controlSize = .regular
        volumeSlider.trackFillColor = .labelColor
        volumeSlider.isContinuous = true
        volumeSlider.target = self
        volumeSlider.action = #selector(volumeChanged)
        volumeSlider.toolTip = String(localized: "Volume")
        volumeSlider.setAccessibilityLabel(String(localized: "Volume"))
        volumeSlider.translatesAutoresizingMaskIntoConstraints = false
        volumeSlider.widthAnchor.constraint(equalToConstant: 118).isActive = true
        volumeSlider.heightAnchor.constraint(equalToConstant: 30).isActive = true

        volumeLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        volumeLabel.textColor = MacColors.secondaryLabel
        volumeLabel.alignment = .trailing
        volumeLabel.setContentHuggingPriority(.required, for: .horizontal)
        volumeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        volumeLabel.widthAnchor.constraint(equalToConstant: 36).isActive = true

        volumeLabel.alphaValue = 0
        let row = NSStackView(views: [volumeLabel, volumeButton, volumeSlider])
        row.orientation = .horizontal
        row.spacing = 4
        row.alignment = .centerY
        refreshVolume()
        return row
    }
}
