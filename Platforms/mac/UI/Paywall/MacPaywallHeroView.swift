import AppKit
import Metal
import MidgarCore
import QuartzCore

/// The top of the Mac paywall, the iPhone's `PaywallHeroView` in AppKit: the listener's most played cover, sharp,
/// with its own light pouring out from behind it on a Metal stage. The light reaches past the hero to the sheet's
/// edges and fades out before the title. It is decoration, hidden from VoiceOver.
final class MacPaywallHeroView: NSView {

    private let stage = MacPaywallHeaderStageView()
    private let coverShadow = NSView()
    private let coverView = NSView()

    private static let bleed = NSEdgeInsets(top: 28, left: 30, bottom: 36, right: 30)
    private static let coverSide: CGFloat = 164
    private static let coverCorner: CGFloat = 13
    private static let breathingRoom: CGFloat = 26

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        setAccessibilityElement(false)
        setAccessibilityHidden(true)
        stage.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stage)
        configureCover()
        NSLayoutConstraint.activate([
            stage.topAnchor.constraint(equalTo: topAnchor, constant: -Self.bleed.top),
            stage.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -Self.bleed.left),
            stage.trailingAnchor.constraint(equalTo: trailingAnchor, constant: Self.bleed.right),
            stage.bottomAnchor.constraint(equalTo: bottomAnchor, constant: Self.bleed.bottom),
            coverView.widthAnchor.constraint(equalToConstant: Self.coverSide),
            coverView.heightAnchor.constraint(equalToConstant: Self.coverSide),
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
        coverShadow.wantsLayer = true
        coverShadow.translatesAutoresizingMaskIntoConstraints = false
        coverShadow.layer?.shadowColor = NSColor.black.cgColor
        coverShadow.layer?.shadowOpacity = 0.55
        coverShadow.layer?.shadowRadius = 20
        coverShadow.layer?.shadowOffset = CGSize(width: 0, height: -10)
        coverShadow.alphaValue = 0
        addSubview(coverShadow)

        coverView.wantsLayer = true
        coverView.translatesAutoresizingMaskIntoConstraints = false
        coverView.layer?.contentsGravity = .resizeAspectFill
        coverView.layer?.cornerRadius = Self.coverCorner
        coverView.layer?.cornerCurve = .continuous
        coverView.layer?.masksToBounds = true
        coverView.layer?.borderWidth = 0.5
        coverView.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        coverView.alphaValue = 0
        addSubview(coverView)
    }

    override func layout() {
        super.layout()
        coverShadow.layer?.shadowPath = CGPath(
            roundedRect: coverShadow.bounds,
            cornerWidth: Self.coverCorner,
            cornerHeight: Self.coverCorner,
            transform: nil
        )
        stage.placeCover(coverView.convert(coverView.bounds, to: stage), corner: Self.coverCorner)
    }

    /// Shows the cover and lights the stage with it; the cover fades in over the light unless Reduce Motion is on.
    func show(_ image: CGImage) {
        coverView.layer?.contents = image
        stage.light(with: image)
        guard coverView.alphaValue == 0 else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            coverView.alphaValue = 1
            coverShadow.alphaValue = 1
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.6
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            coverView.animator().alphaValue = 1
            coverShadow.animator().alphaValue = 1
        }
    }

    /// A cover drawn for a library with no art yet: the paywall's palette with Flaccy's waveform.
    static func placeholderCover(palette: ArtworkPalette) -> CGImage? {
        let side = 360
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let colors = palette.colors.prefix(3).map(\.cgColor)
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: side), end: CGPoint(x: side, y: 0), options: [])
        }
        let configuration = NSImage.SymbolConfiguration(pointSize: 120, weight: .semibold)
            .applying(.init(paletteColors: [NSColor.white.withAlphaComponent(0.9)]))
        if let symbol = NSImage(systemSymbolName: "waveform", accessibilityDescription: nil)?.withSymbolConfiguration(configuration),
           let cgSymbol = symbol.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let size = CGSize(width: cgSymbol.width, height: cgSymbol.height)
            context.draw(cgSymbol, in: CGRect(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2, width: size.width, height: size.height))
        }
        return context.makeImage()
    }
}

/// The Mac paywall's Metal stage: the same loop as the iPhone's, started when it joins a window and ended when it
/// leaves, paused while the window is hidden behind others, at the screen's rate up to 60 and at half the backing
/// pixels, since the light is soft and the cover is AppKit's.
final class MacPaywallHeaderStageView: NSView {

    private let renderer = PaywallHeaderRenderer(pixelFormat: .bgra8Unorm)
    private let metalLayer = CAMetalLayer()
    private var loop: PaywallHeaderLoop?
    private var observers: [NSObjectProtocol] = []
    private var meterTimer: Timer?
    private var geometry = PaywallHeaderGeometry()
    private var pendingCover: CGImage?
    private var uploadedCover: CGImage?

    private static let renderScale: CGFloat = 0.5
    private static let meterInterval: TimeInterval = 1.0 / 15

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        if let renderer {
            metalLayer.device = renderer.device
        }
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = false
        metalLayer.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func makeBackingLayer() -> CALayer { metalLayer }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stop()
        } else {
            start()
        }
    }

    override func layout() {
        super.layout()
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

    func light(with image: CGImage) {
        pendingCover = image
        hangPendingCover()
    }

    private func hangPendingCover() {
        guard let loop, let image = pendingCover, image !== uploadedCover else { return }
        uploadedCover = image
        loop.light(with: image)
    }

    private var backingScale: CGFloat { window?.backingScaleFactor ?? 2 }

    private func pushPlacement() {
        guard let loop, bounds.width > 0 else { return }
        let scale = backingScale * Self.renderScale
        loop.place(geometry, drawableSize: CGSize(width: bounds.width * scale, height: bounds.height * scale))
    }

    private func start() {
        guard loop == nil, let renderer else { return }
        metalLayer.contentsScale = backingScale * Self.renderScale
        let loop = PaywallHeaderLoop(
            renderer: renderer,
            layer: metalLayer,
            rate: Self.rate(for: window),
            stillFrame: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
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

    private static func rate(for window: NSWindow?) -> Float {
        let screenRate = Float(window?.screen?.maximumFramesPerSecond ?? 60)
        let rate = min(screenRate, 60)
        return ProcessInfo.processInfo.isLowPowerModeEnabled ? min(rate, 30) : rate
    }

    private func observe() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: PlaybackEngine.playbackStateDidChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.playbackChanged() }
            },
            center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let window = self.window, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
                    self.loop?.setPaused(!window.occlusionState.contains(.visible))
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

    /// Reads the equalizer's meter while music plays and a tap already measures it; the header never adds a tap.
    private func refreshMeter() {
        guard AudioPlayer.shared.isPlaying, loop != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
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
