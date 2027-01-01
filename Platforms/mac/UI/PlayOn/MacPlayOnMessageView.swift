import AppKit

/// What the popover says when Play On cannot list devices yet: a title, a sentence, and the one thing to do about it.
final class MacPlayOnMessageView: NSView {

    var onAction: (() -> Void)?
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let bodyLabel = NSTextField(wrappingLabelWithString: "")
    private let button = NSButton(title: "", target: nil, action: nil)
    private let spinner = NSProgressIndicator()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.08).cgColor

        let symbol = NSImageView(image: NSImage(systemSymbolName: PlayOnCopy.buttonSymbol, accessibilityDescription: nil) ?? NSImage())
        symbol.symbolConfiguration = .init(pointSize: 24, weight: .medium)
        symbol.contentTintColor = .flaccyAccent
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.alignment = .center
        bodyLabel.font = .systemFont(ofSize: 12)
        bodyLabel.textColor = .secondaryLabelColor
        bodyLabel.alignment = .center
        for label in [titleLabel, bodyLabel] { label.preferredMaxLayoutWidth = 292 }
        button.bezelStyle = .push
        button.controlSize = .large
        button.keyEquivalent = "\r"
        button.target = self
        button.action = #selector(pressed)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        let stack = NSStackView(views: [symbol, spinner, titleLabel, bodyLabel, button])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.setCustomSpacing(12, after: bodyLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(title: String, body: String?, action: String?, busy: Bool) {
        titleLabel.stringValue = title
        bodyLabel.stringValue = body ?? ""
        bodyLabel.isHidden = body == nil
        button.title = action ?? ""
        button.isHidden = action == nil
        if busy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        spinner.isHidden = !busy
    }

    @objc private func pressed() { onAction?() }
}
