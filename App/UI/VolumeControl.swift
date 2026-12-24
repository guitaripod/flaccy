import FlaccyCore
import UIKit

/// The volume of whatever plays the music: this device's own, or the level of the device Play On controls while it controls
/// one. A speaker whose waves follow the level sits at the quiet end and mutes and unmutes; the rest is the bar.
final class VolumeControl: UIView {

    enum Place {
        /// Over the artwork's colours, in the player: white, and in the cover's accent while it works another device.
        case player
        /// On a card in the Play On sheet, which only ever works the device it controls.
        case playOnCard
    }

    let bar: VolumeBar

    /// The cover's colour, which the bar glows in and wears while it works another device.
    var accent: UIColor = .white { didSet { applyLook() } }

    /// Whether a person can see it. The player's lives on in the closed player, where the side buttons should bring up the
    /// system's own volume card.
    var isShown = false { didSet { if isShown != oldValue { refresh(animated: false) } } }

    private let place: Place
    private let system: SystemVolume?
    private let glyph = UIImageView()
    private let muteButton = UIButton(type: .custom)
    private var service: PlayOnService { .shared }
    private var worksAnother = false
    private var levelBeforeMute: Double?
    private var glyphShown = ""

    private static let glyphWidth: CGFloat = 24
    private static let gap: CGFloat = 10
    /// What unmuting brings back when the music was already silent before Flaccy could remember a level.
    private static let quietReturn = 0.25

    init(place: Place) {
        self.place = place
        system = place == .player ? SystemVolume() : nil
        bar = VolumeBar(look: Self.look(place: place, accent: .white, worksAnother: false))
        super.init(frame: .zero)
        semanticContentAttribute = .playback
        if let system { addSubview(system) }
        glyph.contentMode = .left
        glyph.isUserInteractionEnabled = false
        glyph.isAccessibilityElement = false
        glyph.accessibilityElementsHidden = true
        glyph.semanticContentAttribute = .playback
        muteButton.addAction(UIAction { [weak self] _ in self?.toggleMute() }, for: .touchUpInside)
        muteButton.isPointerInteractionEnabled = true
        for view in [bar, glyph, muteButton] { addSubview(view) }
        bar.onSet = { [weak self] in self?.send($0) }
        bar.onShow = { [weak self] in self?.showGlyph(at: $0) }
        system?.onChange = { [weak self] in self?.refresh(animated: true) }
        for name in [PlayOnService.didChange, PlaybackEngine.playbackProgressDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(remoteMayHaveChanged), name: name, object: nil)
        }
        refresh(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    #if DEBUG
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { VolumeExercise.holdIfRequested(bar) }
    }

    func exerciseMutePress() { toggleMute() }
    #endif

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: 44)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let start = Self.glyphWidth + Self.gap
        glyph.frame = CGRect(x: 0, y: 0, width: Self.glyphWidth, height: bounds.height)
        muteButton.frame = CGRect(x: -10, y: 0, width: 44, height: bounds.height)
        bar.frame = CGRect(x: start, y: 0, width: max(bounds.width - start, 0), height: bounds.height)
        system?.frame = bar.frame
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -10, dy: -6).contains(point)
    }

    /// Reads the level again from the device it belongs to, and whether there is one to set.
    func refresh(animated: Bool) {
        let another = place == .playOnCard || service.target != nil
        if another != worksAnother {
            worksAnother = another
            levelBeforeMute = nil
            if bar.isTracking { bar.cancelTracking(with: nil) }
            applyLook()
        }
        system?.isInUse = isShown && !another
        let level = another ? service.remoteVolume : system?.level
        bar.isEnabled = level != nil
        glyph.alpha = level == nil ? 0.35 : 1
        muteButton.isEnabled = level != nil
        bar.accessibilityLabel = [String(localized: "Volume"), another ? service.target.map(service.name(of:)) : nil]
            .compactMap { $0 }.joined(separator: ", ")
        guard let level else { return }
        bar.show(level, animated: animated)
        if window == nil || !animated { showGlyph(at: level) }
        describeMute()
    }

    @objc private func remoteMayHaveChanged() {
        guard place == .playOnCard || worksAnother || service.target != nil else { return }
        refresh(animated: true)
    }

    private func send(_ level: Double) {
        if level > 0 { levelBeforeMute = nil }
        if worksAnother {
            service.setRemoteVolume(level)
        } else {
            system?.set(level)
        }
        describeMute()
    }

    private func toggleMute() {
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.8)
        glyph.addSymbolEffect(.bounce)
        if bar.level > 0 {
            let level = bar.level
            bar.set(0)
            levelBeforeMute = level
        } else {
            bar.set(levelBeforeMute ?? Self.quietReturn)
        }
    }

    private func describeMute() {
        muteButton.accessibilityLabel = bar.level > 0 ? String(localized: "Mute") : String(localized: "Unmute")
    }

    /// The waves light up a step at a time; at silence the speaker is struck through.
    private func showGlyph(at level: Double) {
        let silent = level < 0.005
        let step = (level * 12).rounded(.up) / 12
        let shown = silent ? "off" : "\(step)"
        guard shown != glyphShown else { return }
        let wasSilent = glyphShown == "off"
        let isFirst = glyphShown.isEmpty
        glyphShown = shown
        let configuration = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        let image = silent
            ? UIImage(systemName: "speaker.slash.fill", withConfiguration: configuration)
            : UIImage(systemName: "speaker.wave.3.fill", variableValue: step, configuration: configuration)
        guard let image else { return }
        if !isFirst, silent != wasSilent, window != nil {
            glyph.setSymbolImage(image, contentTransition: .replace)
        } else {
            glyph.image = image
        }
    }

    private func applyLook() {
        bar.look = Self.look(place: place, accent: accent, worksAnother: worksAnother)
        glyph.tintColor = place == .player ? .white.withAlphaComponent(0.75) : .flaccySecondaryLabel
    }

    private static func look(place: Place, accent: UIColor, worksAnother: Bool) -> VolumeBar.Look {
        switch place {
        case .player:
            VolumeBar.Look(
                fill: worksAnother ? accent : .white, track: .white.withAlphaComponent(0.25), glow: accent,
                numberOnFill: .black.withAlphaComponent(0.8), numberOnTrack: .white
            )
        case .playOnCard:
            VolumeBar.Look(
                fill: .tintColor, track: .flaccyTertiaryFill, glow: .tintColor,
                numberOnFill: .flaccyOnAccent, numberOnTrack: .flaccyLabel
            )
        }
    }
}
