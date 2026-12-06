import AppKit

/// The numbered path to a working Flaccy Server, drawn on one rail: a step that is done turns green with a
/// checkmark, the step to do next is filled with the accent, and the ones after it wait. Each step can carry
/// the button that moves it along.
final class MacSetupRail: NSStackView {

    enum State: Equatable {
        case done
        case active
        case waiting
    }

    struct Step: Equatable {
        let title: String
        let detail: String
        var state: State
        var action: Action?

        static func == (lhs: Step, rhs: Step) -> Bool {
            lhs.title == rhs.title && lhs.detail == rhs.detail && lhs.state == rhs.state && lhs.action?.title == rhs.action?.title
        }
    }

    struct Action: Equatable {
        let title: String
        let symbol: String
        let identifier: String
        let handler: () -> Void
        let isEnabled: Bool

        init(title: String, symbol: String, identifier: String, isEnabled: Bool = true, handler: @escaping () -> Void) {
            self.title = title
            self.symbol = symbol
            self.identifier = identifier
            self.isEnabled = isEnabled
            self.handler = handler
        }

        static func == (lhs: Action, rhs: Action) -> Bool {
            lhs.title == rhs.title && lhs.identifier == rhs.identifier && lhs.isEnabled == rhs.isEnabled
        }
    }

    private struct Metrics {
        static let node: CGFloat = 20
        static let line: CGFloat = 2
        static let gap: CGFloat = 10
        static let rowGap: CGFloat = 12
    }

    private var shown: [Step] = []

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 0
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Rebuilds the rail only when a step's words or state change, since the sharing screen renders every few
    /// seconds and a rebuild would flicker under the pointer.
    func show(_ steps: [Step]) {
        guard steps != shown else { return }
        shown = steps
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, step) in steps.enumerated() {
            let row = makeRow(step, number: index + 1, isFirst: index == 0, isLast: index == steps.count - 1)
            addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
    }

    private func makeRow(_ step: Step, number: Int, isFirst: Bool, isLast: Bool) -> NSView {
        let row = NSView()
        let rail = NSView()
        rail.translatesAutoresizingMaskIntoConstraints = false
        let node = makeNode(step.state, number: number)
        let above = makeLine()
        let below = makeLine()
        above.isHidden = isFirst
        below.isHidden = isLast
        rail.addSubview(above)
        rail.addSubview(below)
        rail.addSubview(node)

        let title = NSTextField(labelWithString: step.title)
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = step.state == .waiting ? .secondaryLabelColor : .labelColor
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let detail = NSTextField(wrappingLabelWithString: step.detail)
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let text = NSStackView(views: [title, detail])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        text.translatesAutoresizingMaskIntoConstraints = false
        if let action = step.action {
            let button = PanelButton(title: action.title, action: action.handler)
            button.image = MacSymbolImage.image(action.symbol)
            button.imagePosition = .imageLeading
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.isEnabled = action.isEnabled
            button.setAccessibilityIdentifier(action.identifier)
            let holder = NSStackView(views: [button, NSView()])
            holder.orientation = .horizontal
            text.addArrangedSubview(holder)
            text.setCustomSpacing(8, after: detail)
            holder.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true
        }

        row.addSubview(rail)
        row.addSubview(text)
        row.setAccessibilityElement(true)
        row.setAccessibilityLabel("\(step.title). \(step.detail)")
        NSLayoutConstraint.activate([
            rail.topAnchor.constraint(equalTo: row.topAnchor),
            rail.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            rail.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            rail.widthAnchor.constraint(equalToConstant: Metrics.node),
            node.topAnchor.constraint(equalTo: row.topAnchor, constant: 1),
            node.centerXAnchor.constraint(equalTo: rail.centerXAnchor),
            node.widthAnchor.constraint(equalToConstant: Metrics.node),
            node.heightAnchor.constraint(equalToConstant: Metrics.node),
            above.centerXAnchor.constraint(equalTo: rail.centerXAnchor),
            above.topAnchor.constraint(equalTo: rail.topAnchor),
            above.bottomAnchor.constraint(equalTo: node.topAnchor, constant: -2),
            below.centerXAnchor.constraint(equalTo: rail.centerXAnchor),
            below.topAnchor.constraint(equalTo: node.bottomAnchor, constant: 2),
            below.bottomAnchor.constraint(equalTo: rail.bottomAnchor),
            text.topAnchor.constraint(equalTo: row.topAnchor),
            text.leadingAnchor.constraint(equalTo: rail.trailingAnchor, constant: Metrics.gap),
            text.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            text.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: isLast ? 0 : -Metrics.rowGap),
        ])
        return row
    }

    private func makeLine() -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.flaccySeparator.cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        line.widthAnchor.constraint(equalToConstant: Metrics.line).isActive = true
        return line
    }

    private func makeNode(_ state: State, number: Int) -> NSView {
        let node = NSView()
        node.wantsLayer = true
        node.translatesAutoresizingMaskIntoConstraints = false
        node.layer?.themedCornerRadius = Metrics.node / 2
        node.setAccessibilityElement(false)
        let tint: NSColor
        switch state {
        case .done:
            tint = .systemGreen
            let check = NSImageView(image: MacSymbolImage.image("checkmark") ?? NSImage())
            check.symbolConfiguration = .init(pointSize: 9, weight: .bold)
            check.contentTintColor = .white
            check.translatesAutoresizingMaskIntoConstraints = false
            node.addSubview(check)
            NSLayoutConstraint.activate([
                check.centerXAnchor.constraint(equalTo: node.centerXAnchor),
                check.centerYAnchor.constraint(equalTo: node.centerYAnchor),
            ])
        case .active:
            tint = .flaccyAccent
            addNumber(number, color: .white, to: node)
        case .waiting:
            tint = NSColor.flaccyLabel.withAlphaComponent(0.1)
            addNumber(number, color: .secondaryLabelColor, to: node)
        }
        node.layer?.backgroundColor = tint.cgColor
        return node
    }

    private func addNumber(_ number: Int, color: NSColor, to node: NSView) {
        let label = NSTextField(labelWithString: number.formatted())
        label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        label.textColor = color
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setAccessibilityElement(false)
        node.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: node.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: node.centerYAnchor),
            label.widthAnchor.constraint(equalToConstant: Metrics.node),
            label.heightAnchor.constraint(equalToConstant: Metrics.node),
        ])
    }
}
