import AppKit

/// The window of the floating lyrics: over every app, every Space and a film in full screen, there while Flaccy is hidden,
/// never taking the keyboard, moved by dragging it anywhere, and back where it was left the next time.
final class MacFloatingLyricsPanel: NSPanel {

    private static let placeName = "FlaccyFloatingLyrics"
    private static let firstSize = NSSize(width: 460, height: 150)
    private static let margin: CGFloat = 24

    let lyrics = MacFloatingLyricsView()

    init() {
        super.init(
            contentRect: NSRect(origin: .zero, size: Self.firstSize), styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false
        )
        title = FloatingLyricsCopy.title
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        canHide = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        isOpaque = false
        backgroundColor = .clear
        animationBehavior = .utilityWindow
        minSize = NSSize(width: 220, height: 64)
        maxSize = NSSize(width: 1400, height: 900)
        contentView = lyrics
        takePlace()
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func apply(ground: Double, letsClicksThrough: Bool) {
        ignoresMouseEvents = letsClicksThrough
        hasShadow = ground > 0.5
        lyrics.setGround(ground)
    }

    /// Where it was left, or the foot of the screen at the right, clear of a Dock and of most of what is read.
    private func takePlace() {
        let isKnown = setFrameUsingName(Self.placeName)
        setFrameAutosaveName(Self.placeName)
        let isInSight = NSScreen.screens.contains { $0.visibleFrame.intersection(frame).width > 80 && $0.visibleFrame.intersection(frame).height > 30 }
        guard !isKnown || !isInSight, let room = NSScreen.main?.visibleFrame else { return }
        setFrame(NSRect(
            x: room.maxX - Self.firstSize.width - Self.margin, y: room.minY + Self.margin, width: Self.firstSize.width, height: Self.firstSize.height
        ), display: false)
    }
}
