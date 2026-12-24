import AppKit
import FlaccyCore

/// Says why a page has nothing on it, with the way out.
final class MacDiscoverTroubleView: NSView {

    private let icon = NSImageView()
    private let titleLabel = MacDiscoverText.label(20, .bold, lines: 2)
    private let detailLabel = MacDiscoverText.label(13.5, .regular, .secondaryLabelColor, lines: 4)
    private var button: GlassCapsuleButton?
    private var said = ""
    var onPress: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        icon.contentTintColor = .secondaryLabelColor
        icon.imageScaling = .scaleNone
        for label in [titleLabel, detailLabel] { label.alignment = .center }
        for view in [icon, titleLabel, detailLabel] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    func show(symbol: String, title: String, detail: String, button words: String) {
        icon.image = MacSymbolImage.configured(symbol, pointSize: 38, weight: .regular)
        titleLabel.stringValue = title
        detailLabel.stringValue = detail
        if said != words {
            said = words
            button?.removeFromSuperview()
            let fresh = GlassCapsuleButton(title: words, symbolName: nil)
            fresh.onClick = { [weak self] in self?.onPress?() }
            addSubview(fresh)
            button = fresh
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = min(bounds.width - 48, 460)
        let x = (bounds.width - width) / 2
        let (title, detail) = (MacDiscoverText.height(of: titleLabel, in: width), MacDiscoverText.height(of: detailLabel, in: width))
        let size = button?.fittingSize ?? .zero
        var y = max((bounds.height - 52 - 14 - title - 6 - detail - 20 - size.height) / 2, 12)
        icon.frame = NSRect(x: bounds.midX - 40, y: y, width: 80, height: 52)
        y += 66
        titleLabel.place(x: x, y: y, width: width, height: title)
        y += title + 6
        detailLabel.place(x: x, y: y, width: width, height: detail)
        y += detail + 20
        button?.frame = NSRect(x: bounds.midX - size.width / 2, y: y, width: size.width, height: size.height)
    }
}

/// The shape of Discover's page while its first files are on their way, as soft blocks that breathe in a wave. It waits a
/// moment before it shows, so a quick answer goes straight to the page.
final class MacDiscoverSkeletonView: NSView {

    private static let patience: TimeInterval = 0.25
    private var blocks: [CALayer] = []
    private var pending: DispatchWorkItem?
    private var front: Discover.Front?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        alphaValue = 0
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func appear() {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.3
                self.animator().alphaValue = 1
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience, execute: work)
    }

    /// Fades out under the page as it arrives.
    func dismiss() {
        pending?.cancel()
        guard alphaValue > 0 else { return removeFromSuperview() }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            self.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.removeFromSuperview() }
        }
    }

    /// Draws the page as `front` would lay it out.
    func show(_ front: Discover.Front) {
        guard front != self.front || blocks.isEmpty else { return }
        self.front = front
        blocks.forEach { $0.removeFromSuperlayer() }
        blocks = []
        let usable = bounds.width - 2 * front.margin
        let height = front.hasStage ? front.stageHeight : MacDiscoverTodayView.lyingHeight(usable, lines: front.lines)
        add(CGRect(x: front.margin, y: 4, width: front.hasStage ? front.today : usable, height: height), radius: 22)
        var x = front.margin + front.today + front.gap
        for _ in 0..<front.lists {
            for place in 0..<front.places {
                add(CGRect(x: x, y: 4 + 44 + Discover.Board.placeHeight * CGFloat(place), width: front.list, height: Discover.Board.placeHeight - 12), radius: 10)
            }
            x += front.list + front.gap
        }
        var y = 4 + height + 28
        let (cover, gap) = front.shelf(between: MacDiscoverShelfView.gap)
        while y < bounds.height {
            add(CGRect(x: front.margin, y: y, width: 170, height: 20), radius: 6)
            var x = front.margin
            while x < bounds.width {
                add(CGRect(x: x, y: y + 54, width: cover, height: cover), radius: 10)
                x += cover + gap
            }
            y += MacDiscoverShelfView.height(cover: cover, holdsDoors: false) + 14
        }
        breathe()
    }

    /// Mirrored for a page that is read from the right.
    private func add(_ frame: CGRect, radius: CGFloat) {
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        let block = CALayer()
        block.frame = isReversed ? CGRect(x: bounds.width - frame.maxX, y: frame.minY, width: frame.width, height: frame.height) : frame
        block.cornerRadius = radius
        block.cornerCurve = .continuous
        effectiveAppearance.performAsCurrentDrawingAppearance { block.backgroundColor = MacColors.fill(0.08, light: 0.06).cgColor }
        layer?.addSublayer(block)
        blocks.append(block)
    }

    private func breathe() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let now = CACurrentMediaTime()
        for (place, block) in blocks.enumerated() {
            let pulse = CABasicAnimation(keyPath: "opacity")
            (pulse.fromValue, pulse.toValue, pulse.duration) = (1, 0.45, 0.8)
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pulse.beginTime = now + Double(place) * 0.04
            pulse.fillMode = .backwards
            block.add(pulse, forKey: "breathe")
        }
    }
}
