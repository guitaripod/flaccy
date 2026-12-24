import AppKit
import FlaccyCore

/// A column of an album's page that scrolls on its own: its parts one under the other, and under the last column's where
/// everything comes from.
final class MacDiscoverColumn: NSScrollView {

    private static let gap: CGFloat = 32

    private let parts: [MacDiscoverPart]
    private let sources: MacDiscoverSourcesView?
    private let document = FlippedView()
    /// What is left free on both sides of the parts.
    private let margin: CGFloat
    /// What is left free above them.
    var top: CGFloat = 4
    private var laid: CGFloat = 0

    init(_ parts: [MacDiscoverPart], sources: MacDiscoverSourcesView?, margin: CGFloat) {
        self.parts = parts
        self.sources = sources
        self.margin = margin
        super.init(frame: .zero)
        documentView = document
        hasVerticalScroller = true
        scrollerStyle = .overlay
        scrollerKnobStyle = .light
        drawsBackground = false
        automaticallyAdjustsContentInsets = false
        for part in parts {
            part.bleed = margin
            part.onResize = { [weak self] in self?.lay() }
            document.addSubview(part)
        }
        sources.map(document.addSubview)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        guard contentView.bounds.width != laid else { return }
        lay()
    }

    /// Puts every part under the one before it. A part with nothing in it takes no room.
    func lay() {
        laid = contentView.bounds.width
        let width = laid - 2 * margin
        guard width > 0 else { return }
        var y = top
        for part in parts where !part.isHidden {
            let height = part.arrange(in: width)
            part.frame = NSRect(x: margin, y: y, width: width, height: height)
            y += height + Self.gap
        }
        if let sources {
            let height = sources.height(in: width)
            sources.frame = NSRect(x: margin, y: y, width: width, height: height)
            y += height + Self.gap
        }
        document.setFrameSize(NSSize(width: laid, height: y))
    }

    #if DEBUG
    /// Moves the column down by a share of its length, for a capture.
    func demoScroll(to share: CGFloat) {
        let end = document.frame.height + contentInsets.bottom - contentView.bounds.height
        contentView.scroll(to: NSPoint(x: 0, y: max(end, 0) * share))
        reflectScrolledClipView(contentView)
    }
    #endif
}
