import AppKit

/// One place the music can go, in the Play On popover: the device's kind, its name and what it does now, and on the trailing
/// edge moving bars while it plays, a spinner while the music is on its way there, or a check once it is. Hovering lights the
/// row and shows the arrow that sends the music off.
final class MacPlayOnPlaceRow: NSView {

    struct Model: Equatable {
        var name: String
        var status: String
        var symbol: String
        var isPlaying: Bool
        var isComing: Bool
        var hasLanded: Bool
        var spoken: String
    }

    var onClick: (() -> Void)?
    private let tile = NSView()
    private let icon = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let bars = PlayingBarsView()
    private let end = NSImageView()
    private let spinner = NSProgressIndicator()
    private var model: Model?
    private var isHovered = false
    private var isPressed = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        tile.wantsLayer = true
        tile.layer?.cornerRadius = 8
        tile.layer?.cornerCurve = .continuous
        icon.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        icon.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(icon)

        nameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingTail
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        for label in [nameLabel, statusLabel] {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let labels = NSStackView(views: [nameLabel, statusLabel])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1
        labels.setHuggingPriority(.init(1), for: .horizontal)

        bars.tint = .flaccyAccent
        end.symbolConfiguration = .init(pointSize: 15, weight: .semibold)
        end.contentTintColor = .flaccyAccent
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        let row = NSStackView(views: [tile, labels, bars, spinner, end])
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .centerY
        row.setCustomSpacing(8, after: bars)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: 32),
            tile.heightAnchor.constraint(equalToConstant: 32),
            icon.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        refreshBackground()
    }

    func apply(_ model: Model) {
        guard model != self.model else { return }
        let wasPlaying = self.model?.isPlaying ?? false
        self.model = model
        nameLabel.stringValue = model.name
        statusLabel.stringValue = model.status
        statusLabel.toolTip = model.status
        icon.image = NSImage(systemSymbolName: model.symbol, accessibilityDescription: nil)
        icon.contentTintColor = model.hasLanded ? .flaccyOnAccent : .flaccyAccent
        tile.layer?.backgroundColor = NSColor.flaccyAccent.withAlphaComponent(model.hasLanded ? 1 : 0.16).cgColor
        bars.isHidden = !model.isPlaying || model.isComing
        spinner.isHidden = !model.isComing
        if model.isComing { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        if model.isPlaying != wasPlaying { bars.setPlaying(model.isPlaying) }
        setAccessibilityLabel(model.spoken)
        setAccessibilityValue(model.status)
        refreshBackground()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { bars.setPlaying(model?.isPlaying ?? false) }
    }

    private func refreshBackground() {
        let isBusy = model.map { $0.isComing || $0.hasLanded } ?? false
        let fill: NSColor = if isPressed {
            .labelColor.withAlphaComponent(0.12)
        } else if isHovered || isBusy {
            .labelColor.withAlphaComponent(0.06)
        } else {
            .clear
        }
        layer?.backgroundColor = fill.cgColor
        let symbol = model?.hasLanded == true ? "checkmark.circle.fill" : "arrow.up.forward.circle.fill"
        end.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        end.isHidden = model?.isComing == true
        end.alphaValue = isHovered || model?.hasLanded == true ? 1 : 0.35
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshBackground()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        refreshBackground()
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        refreshBackground()
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        refreshBackground()
        guard inside else { return }
        onClick?()
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }
}
