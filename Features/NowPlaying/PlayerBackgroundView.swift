import FlaccyCore
import FlaccyResonance
import MediaAccessibility
import MidgarCore
import UIKit

/// What stands behind the player: water the music moves, which the cover floats on, or the cover's colours drifting by
/// themselves where a person wants no motion or there is nothing to draw the water with. Whoever owns it says what plays and
/// what it looks like; which of the two shows it is this view's own business.
final class PlayerBackgroundView: UIView {

    /// Told when the water has come or gone.
    var onWaterChange: (() -> Void)?
    /// Told when the player has come into sight or left it.
    var onSightChange: (() -> Void)?
    /// Told before the water shows nothing any more, which happens while nobody looks.
    var onWaterEmpty: (() -> Void)?
    private(set) var water: ResonanceWaterView?

    private var field: NowPlayingBackdropView?
    private var making: Task<Void, Never>?
    private var isMakingLater = false
    private var cannotHaveWater = false
    private let feed = PlayerWaterFeed()
    private var palette: ArtworkPalette?
    private var cover: UIImage?
    private var picture: (image: UIImage?, look: BackdropLook) = (nil, .automatic)
    private var layout: ResonanceLayout?
    private var coverScale: Float = 1
    private var page: Float = 0
    private var hasLanded = true
    private var isPaused = true
    private var holdsStill = false
    private var isScrubbing = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .black
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(wishesDidChange), name: PlayerWaterSetting.didChange, object: nil)
        center.addObserver(self, selector: #selector(wishesDidChange), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        for name in [ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
            center.addObserver(self, selector: #selector(strengthDidChange), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(flashesDidChange), name: Notification.Name(kMADimFlashingLightsChangedNotification as String), object: nil)
        settle(after: Self.launchRoom)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static var wantsWater: Bool {
        PlayerWaterSetting.isOn && !UIAccessibility.isReduceMotionEnabled
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        water?.frame = bounds
        field?.frame = bounds
    }

    @objc private func wishesDidChange() {
        settle()
    }

    /// The system says so from a thread of its own.
    @objc private nonisolated func strengthDidChange() {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.water?.setCalm(Self.savesStrength) }
        }
    }

    @objc private nonisolated func flashesDidChange() {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.water?.setDimmed(MADimFlashingLightsEnabled()) }
        }
    }

    /// A hot device, and one that saves its battery, shows half as many pictures a second.
    private static var savesStrength: Bool {
        let device = ProcessInfo.processInfo
        return device.isLowPowerModeEnabled || device.thermalState == .serious || device.thermalState == .critical
    }

    /// The player is made while the app starts, which needs the chip itself: the water waits this long unless somebody
    /// opens the player first.
    private static let launchRoom: Duration = .seconds(2)

    /// Puts up what the person wants to see. The water is made off the main thread, over black that is its own colour.
    private func settle(after wait: Duration? = nil) {
        guard Self.wantsWater, !cannotHaveWater else {
            making?.cancel()
            making = nil
            dropWater()
            showField()
            return
        }
        guard water == nil else { return }
        if making != nil {
            guard isMakingLater, wait == nil else { return }
            making?.cancel()
        }
        isMakingLater = wait != nil
        making = Task { [weak self] in
            if let wait {
                try? await Task.sleep(for: wait)
                guard !Task.isCancelled else { return }
                self?.isMakingLater = false
            }
            let water = await ResonanceWaterView.make()
            guard let self, !Task.isCancelled else { return }
            making = nil
            guard let water else {
                cannotHaveWater = true
                return showField()
            }
            show(water)
        }
    }

    private func showField() {
        guard field == nil else { return }
        let field = NowPlayingBackdropView(frame: bounds)
        addSubview(field)
        self.field = field
        if let palette { field.apply(palette, animated: false) }
        field.setPicture(picture.image, look: picture.look, animated: false)
        field.setHoldsStill(holdsStill)
        field.setPaused(isPaused || isScrubbing)
    }

    private func show(_ water: ResonanceWaterView) {
        field?.removeFromSuperview()
        field = nil
        water.frame = bounds
        addSubview(water)
        self.water = water
        if let layout { water.lay(layout, over: 0) }
        water.setCoverScale(coverScale, over: 0, damping: Self.breathDamping)
        water.setPage(page, over: 0)
        water.setCalm(Self.savesStrength)
        water.setDimmed(MADimFlashingLightsEnabled())
        showCover(over: 0)
        showPicture(over: 0)
        water.onEmpty = { [weak self] in self?.onWaterEmpty?() }
        feed.water = water
        water.setOutOfSight(isPaused)
        onWaterChange?()
    }

    private func dropWater() {
        guard let water else { return }
        feed.water = nil
        water.setOutOfSight(true)
        water.removeFromSuperview()
        self.water = nil
        onWaterChange?()
    }

    func apply(_ palette: ArtworkPalette, animated: Bool) {
        self.palette = palette
        field?.apply(palette, animated: animated)
        if cover == nil { showCover(over: animated ? 0.6 : 0) }
    }

    /// The cover the water mirrors. `seconds` is how long the cover on screen takes to change.
    func setCover(_ image: UIImage?, over seconds: Double) {
        cover = image
        showCover(over: seconds)
    }

    private func showCover(over seconds: Double) {
        guard let water else { return }
        let colours = (palette?.simdColors ?? []).prefix(4).map { SIMD3($0.x, $0.y, $0.z) * 0.8 }
        water.show(cover: cover?.cgImage, colours: colours.isEmpty ? [SIMD3(repeating: 0.2)] : colours, over: seconds)
    }

    func setPicture(_ image: UIImage?, look: BackdropLook, animated: Bool) {
        picture = (image, look)
        field?.setPicture(image, look: look, animated: animated)
        showPicture(over: animated ? 0.8 : 0)
    }

    /// Follows a finger on the strength slider, so nothing is animated.
    func setLook(_ look: BackdropLook) {
        picture.look = look
        field?.setLook(look)
        guard picture.image != nil else { return }
        water?.setPicture(strength: Self.strength(look), reflection: Self.reflection(look), over: 0)
    }

    private func showPicture(over seconds: Double) {
        guard let image = picture.image?.cgImage else { return water?.show(picture: nil, strength: 0, reflection: 1, over: seconds) ?? () }
        water?.show(picture: image, strength: Self.strength(picture.look), reflection: Self.reflection(picture.look), over: seconds)
    }

    private static func strength(_ look: BackdropLook) -> Float {
        Float(look.clarity)
    }

    /// The mirrored cover gives way to a picture that is meant to be seen.
    private static func reflection(_ look: BackdropLook) -> Float {
        Float(min(look.colors / BackdropLook.automatic.colors, 1))
    }

    var isInSight: Bool { !isPaused }

    func setPaused(_ paused: Bool) {
        let isNews = paused != isPaused
        isPaused = paused
        if !paused, water == nil { settle() }
        field?.setPaused(paused || isScrubbing)
        water?.setOutOfSight(paused)
        feed.isInSight = !paused
        if isNews { onSightChange?() }
    }

    func setHoldsStill(_ still: Bool) {
        holdsStill = still
        field?.setHoldsStill(still)
    }

    /// The colours stand still under a finger on the scrubber, whose own frames they would take; the water does not.
    func setScrubbing(_ scrubbing: Bool) {
        isScrubbing = scrubbing
        field?.setPaused(isPaused || scrubbing)
    }

    func lay(_ layout: ResonanceLayout, over seconds: Double) {
        self.layout = layout
        water?.lay(layout, over: seconds)
    }

    /// The cover draws back and comes forward by a spring this strongly damped, in its view as on the water.
    static let breathDamping = 0.76

    func setCoverScale(_ scale: CGFloat, over seconds: Double) {
        coverScale = Float(scale)
        water?.setCoverScale(coverScale, over: seconds, damping: Self.breathDamping)
    }

    /// Whether the cover lies on the water, or flies between it and the small player.
    func setCoverLanded(_ landed: Bool) {
        guard landed != hasLanded else { return }
        hasLanded = landed
        water?.setLanded(landed)
    }

    /// How far lyrics, the queue or the notes have taken the cover's place, from 0 to 1. Called inside an animation it moves
    /// as long as that does, and else at once.
    func setPage(_ share: CGFloat) {
        page = min(max(Float(share), 0), 1)
        water?.setPage(page, over: UIView.inheritedAnimationDuration)
    }

    /// Where the song is, for the scrubber's line while the song stands still.
    func setProgress(_ seconds: TimeInterval, of duration: TimeInterval) {
        water?.setProgress(seconds, of: duration)
    }
}
