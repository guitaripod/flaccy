import AppKit

/// A column of the main window that gives its content a size and is never asked for another.
///
/// The split view holds a column more loosely than a label or a picture resists being cut, so a page tied to the edges of
/// its column passed its wishes on: a row of long names narrowed the sidebar, and once there was nothing left to take, the
/// split view grew past the edge of the window. What goes into `content` is laid out against a frame set by hand, so a page
/// with too little room shortens its own texts instead.
final class MacColumnHostView: NSView {

    let content = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        content.autoresizingMask = []
        addSubview(content)
    }

    required init?(coder: NSCoder) { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fill()
    }

    override func layout() {
        super.layout()
        fill()
    }

    private func fill() {
        if content.frame != bounds { content.frame = bounds }
    }
}
