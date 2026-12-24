import AppKit

/// A row of the library's sidebar. macOS lays a view of its own behind the selected row of a source list, in the accent
/// of System Settings, and never asks the row to draw its selection. Under a theme that view is put out of sight and the
/// row fills the same place with the theme's accent, as the sidebar of the Settings window does, or with a trace of it
/// while the keyboard is elsewhere.
final class MacThemedRowView: NSTableRowView {

    private static let corner: CGFloat = 7
    private static let trace: CGFloat = 0.16

    override var isSelected: Bool {
        didSet { needsDisplay = true }
    }

    override var isEmphasized: Bool {
        didSet { needsDisplay = true }
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle {
        guard MacThemeHooks.paints else { return super.interiorBackgroundStyle }
        return isSelected && isEmphasized ? .emphasized : .normal
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        systemSelection?.isHidden = MacThemeHooks.paints
    }

    override func layout() {
        super.layout()
        systemSelection?.isHidden = MacThemeHooks.paints
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard MacThemeHooks.paints, isSelected, let place = systemSelection?.frame else { return }
        NSColor.flaccyAccent.withAlphaComponent(isEmphasized ? 1 : Self.trace).setFill()
        let radius = ThemeShape.radius(Self.corner)
        NSBezierPath(roundedRect: place, xRadius: radius, yRadius: radius).fill()
    }

    private var systemSelection: NSView? {
        subviews.first { $0 is NSVisualEffectView }
    }
}
