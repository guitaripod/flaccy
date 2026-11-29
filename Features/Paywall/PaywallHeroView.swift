import Metal
import MidgarCore
import QuartzCore
import UIKit

/// The top of the iPhone and iPad paywall: the listener's most played cover, sharp, with its own light pouring
/// out from behind it on a Metal stage (`PaywallHeaderLoop`). The light reaches past the hero's bounds to the
/// sheet's edges and fades out before the title, so the hero sits in the content's margins while its light does not.
/// It is decoration: VoiceOver reads the title below it.
final class PaywallHeroView: UIView {

    private let stage = PaywallHeaderStageView()
    private let coverShadow = UIView()
    private let coverView = UIImageView()
    private var coverSideConstraint: NSLayoutConstraint?

    /// The height of the sheet the hero is in. A short sheet, such as an iPad's form sheet on its side, gets a
    /// smaller cover so the plans start higher.
    var sheetHeight: CGFloat = .greatestFiniteMagnitude {
        didSet { if sheetHeight != oldValue { setNeedsLayout() } }
    }

    /// How far the light reaches past the hero: the content's side margins, the sheet's top inset, and room below
    /// for it to fade.
    private static let bleed = UIEdgeInsets(top: 28, left: 24, bottom: 40, right: 24)
    private static let coverCorner: CGFloat = 14
    private static let breathingRoom: CGFloat = 30

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        accessibilityElementsHidden = true
        stage.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stage)
        configureCover()
        let side = coverView.widthAnchor.constraint(equalToConstant: 176)
        coverSideConstraint = side
        NSLayoutConstraint.activate([
            stage.topAnchor.constraint(equalTo: topAnchor, constant: -Self.bleed.top),
            stage.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -Self.bleed.left),
            stage.trailingAnchor.constraint(equalTo: trailingAnchor, constant: Self.bleed.right),
            stage.bottomAnchor.constraint(equalTo: bottomAnchor, constant: Self.bleed.bottom),
            side,
            coverView.heightAnchor.constraint(equalTo: coverView.widthAnchor),
            coverView.centerXAnchor.constraint(equalTo: centerXAnchor),
            coverView.topAnchor.constraint(equalTo: topAnchor, constant: Self.breathingRoom),
            coverView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.breathingRoom),
            coverShadow.topAnchor.constraint(equalTo: coverView.topAnchor),
            coverShadow.leadingAnchor.constraint(equalTo: coverView.leadingAnchor),
            coverShadow.trailingAnchor.constraint(equalTo: coverView.trailingAnchor),
            coverShadow.bottomAnchor.constraint(equalTo: coverView.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func configureCover() {
        coverShadow.translatesAutoresizingMaskIntoConstraints = false
        coverShadow.layer.shadowColor = UIColor.black.cgColor
        coverShadow.layer.shadowOpacity = 0.55
        coverShadow.layer.shadowRadius = 22
        coverShadow.layer.shadowOffset = CGSize(width: 0, height: 12)
        coverShadow.alpha = 0
        addSubview(coverShadow)

        coverView.translatesAutoresizingMaskIntoConstraints = false
        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.layer.cornerRadius = Self.coverCorner
        coverView.layer.cornerCurve = .continuous
        coverView.layer.borderWidth = 0.5
        coverView.layer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor
        coverView.alpha = 0
        addSubview(coverView)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = min(196, max(148, bounds.width * 0.5), max(132, sheetHeight * 0.26)).rounded()
        if coverSideConstraint?.constant != side {
            coverSideConstraint?.constant = side
        }
        coverShadow.layer.shadowPath = UIBezierPath(
            roundedRect: coverShadow.bounds,
            cornerRadius: Self.coverCorner
        ).cgPath
        stage.placeCover(coverView.convert(coverView.bounds, to: stage), corner: Self.coverCorner)
    }

    /// Shows the cover and lights the stage with it. The cover settles in from a touch smaller while the light
    /// fades up behind it, or simply appears under Reduce Motion.
    func show(_ image: CGImage) {
        coverView.image = UIImage(cgImage: image)
        stage.light(with: image)
        guard coverView.alpha == 0 else { return }
        if UIAccessibility.isReduceMotionEnabled {
            coverView.alpha = 1
            coverShadow.alpha = 1
            return
        }
        coverView.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        coverShadow.transform = coverView.transform
        UIView.animate(withDuration: 0.7, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0) {
            self.coverView.alpha = 1
            self.coverShadow.alpha = 1
            self.coverView.transform = .identity
            self.coverShadow.transform = .identity
        }
    }

    /// A cover drawn for a library with no art yet: the paywall's palette with Flaccy's waveform, so the hero is
    /// never an empty frame.
    static func placeholderCover(palette: ArtworkPalette) -> CGImage? {
        let side: CGFloat = 360
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            let colors = palette.colors.prefix(3).map(\.cgColor)
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: side, y: side), options: [])
            }
            let symbol = UIImage(
                systemName: "waveform",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 120, weight: .semibold)
            )?.withTintColor(UIColor.white.withAlphaComponent(0.9), renderingMode: .alwaysOriginal)
            if let symbol {
                let origin = CGPoint(x: (side - symbol.size.width) / 2, y: (side - symbol.size.height) / 2)
                symbol.draw(at: origin)
            }
        }
        return image.cgImage
    }
}

/// The Metal stage behind the cover. It starts its loop when it joins a window and ends it when it leaves, hears
/// the player and the equalizer's meter while it is up, pauses in the background, and drops to 30 frames a second
/// in Low Power Mode. The light is drawn at half the screen's pixels: it is soft everywhere, and the sharp cover
/// is UIKit's.
final class PaywallHeaderStageView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }

    private let renderer = PaywallHeaderRenderer(pixelFormat: .bgra8Unorm)
    private var loop: PaywallHeaderLoop?
    private var observers: [NSObjectProtocol] = []
    private var meterTimer: Timer?
    private var geometry = PaywallHeaderGeometry()
    private var pendingCover: CGImage?
    private var uploadedCover: CGImage?

    private static let renderScale: CGFloat = 0.5
    private static let meterInterval: TimeInterval = 1.0 / 15

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isOpaque = false
        if let metalLayer = layer as? CAMetalLayer, let renderer {
            metalLayer.device = renderer.device
            metalLayer.pixelFormat = .bgra8Unorm
            metalLayer.framebufferOnly = true
            metalLayer.isOpaque = false
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stop()
        } else {
            start()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        pushPlacement()
    }

    func placeCover(_ rect: CGRect, corner: CGFloat) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let height = bounds.height
        geometry = PaywallHeaderGeometry(
            coverCenter: SIMD2(Float(rect.midX / bounds.width), Float(rect.midY / height)),
            coverHalf: Float(rect.width / 2 / height),
            coverRadius: Float(corner / height)
        )
        pushPlacement()
    }

    /// Uploads the cover off the main thread and hangs it once the loop runs.
    func light(with image: CGImage) {
        pendingCover = image
        hangPendingCover()
    }

    private func hangPendingCover() {
        guard let loop, let image = pendingCover, image !== uploadedCover else { return }
        uploadedCover = image
        loop.light(with: image)
    }

    private func pushPlacement() {
        guard let loop, bounds.width > 0 else { return }
        let scale = (window?.screen.scale ?? 2) * Self.renderScale
        loop.place(geometry, drawableSize: CGSize(width: bounds.width * scale, height: bounds.height * scale))
    }

    private func start() {
        guard loop == nil, let renderer, let metalLayer = layer as? CAMetalLayer else { return }
        metalLayer.contentsScale = (window?.screen.scale ?? 2) * Self.renderScale
        let loop = PaywallHeaderLoop(
            renderer: renderer,
            layer: metalLayer,
            rate: Self.rate(for: window),
            stillFrame: UIAccessibility.isReduceMotionEnabled
        )
        self.loop = loop
        pushPlacement()
        loop.setPlaying(AudioPlayer.shared.isPlaying)
        loop.start()
        uploadedCover = nil
        hangPendingCover()
        observe()
        refreshMeter()
    }

    private func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        meterTimer?.invalidate()
        meterTimer = nil
        loop?.stop()
        loop = nil
    }

    /// The screen's own rate up to 60: the light is slow, and 60 keeps it smooth on every screen without asking a
    /// ProMotion display for 120 while a sheet is open. Low Power Mode halves it.
    private static func rate(for window: UIWindow?) -> Float {
        let screenRate = Float(window?.screen.maximumFramesPerSecond ?? 60)
        let rate = min(screenRate, 60)
        return ProcessInfo.processInfo.isLowPowerModeEnabled ? min(rate, 30) : rate
    }

    private func observe() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: PlaybackEngine.playbackStateDidChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.playbackChanged() }
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.loop?.setPaused(true) }
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !UIAccessibility.isReduceMotionEnabled else { return }
                    self.loop?.setPaused(false)
                }
            },
            center.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.loop?.setRate(Self.rate(for: self.window))
                }
            },
        ]
    }

    private func playbackChanged() {
        loop?.setPlaying(AudioPlayer.shared.isPlaying)
        refreshMeter()
    }

    /// Reads the equalizer's meter while music plays and a tap is already measuring it. The header never attaches
    /// a tap of its own: that would put the paywall in the audio path of a song that was bit-perfect.
    private func refreshMeter() {
        guard AudioPlayer.shared.isPlaying, loop != nil, !UIAccessibility.isReduceMotionEnabled else {
            meterTimer?.invalidate()
            meterTimer = nil
            loop?.setLevel(0)
            return
        }
        guard meterTimer == nil else { return }
        let timer = Timer(timeInterval: Self.meterInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                let peak = EqualizerEngine.shared.meter()?.peak ?? 0
                self?.loop?.setLevel(peak)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }
}
