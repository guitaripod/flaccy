import AppKit
import FlaccyCore

/// The filters of a wall on the Mac: what is left out, the least the critics must have given, and the genre, the decade
/// and the kind, each choice with how many albums it would leave.
final class MacDiscoverFiltersView: NSScrollView {

    private static let fewest = 8
    private static let (rowHeight, switchHeight): (CGFloat, CGFloat) = (27, 30)

    private struct Choice {
        let key: String
        let name: String
        let count: Int?
        let isOn: Bool
        let change: (inout Discover.Filter) -> Void
    }

    private struct Group {
        let name: String
        let choices: [Choice]
    }

    private let document = FlippedView()
    private let clear = MacHomeLinkButton(title: String(localized: "Clear Filters"))
    private let ownedLabel = MacDiscoverText.label(13, .regular)
    private let ownedSwitch = NSSwitch()
    private var headings: [String: NSTextField] = [:]
    private var folds: [String: MacHomeLinkButton] = [:]
    private var rows: [String: MacDiscoverChoiceRow] = [:]
    private var order: [String] = []
    private var groups: [Group] = []
    private var opened: Set<String> = []
    private var filter = Discover.Filter()
    private var laid: CGFloat = 0
    var onChoose: ((Discover.Filter) -> Void)?

    init() {
        super.init(frame: .zero)
        documentView = document
        hasVerticalScroller = true
        scrollerStyle = .overlay
        drawsBackground = false
        ownedLabel.stringValue = String(localized: "Hide What I Own")
        ownedLabel.setAccessibilityElement(false)
        ownedSwitch.controlSize = .mini
        ownedSwitch.setAccessibilityLabel(ownedLabel.stringValue)
        ownedSwitch.target = self
        ownedSwitch.action = #selector(ownedPressed)
        clear.onClick = { [weak self] in self?.onChoose?(Discover.Filter()) }
        for view in [clear, ownedLabel, ownedSwitch] { document.addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// How tall everything is together, for a popover that is no taller than it has to be.
    var wholeHeight: CGFloat { document.frame.height }

    func show(_ model: DiscoverWallModel) {
        filter = model.filter
        ownedSwitch.state = filter.hidesOwned ? .on : .off
        groups = Self.groups(of: model).filter { $0.choices.count > 1 || $0.choices.contains(where: \.isOn) }
        lay()
    }

    private static func groups(of model: DiscoverWallModel) -> [Group] {
        let (filter, choices) = (model.filter, model.choices)
        var groups = [
            Group(name: String(localized: "Critics"), choices: Discover.Filter.scores.map { score in
                Choice(key: "score \(score)", name: String(localized: "\(score) and up"), count: nil, isOn: filter.score == score) { $0.score = $0.score == score ? 0 : score }
            }),
            Group(name: String(localized: "Genre"), choices: choices.families.map { family in
                Choice(key: "family \(family.value)", name: DiscoverCopy.family(family.value), count: family.count, isOn: filter.family == family.value) { filter in
                    filter.family = filter.family == family.value ? nil : family.value
                    filter.genre = nil
                }
            }),
        ]
        if filter.family != nil, let world = model.world {
            groups.append(Group(name: String(localized: "Style"), choices: choices.genres.map { genre in
                Choice(key: "genre \(genre.value)", name: world.catalog.genres[genre.value].name, count: genre.count, isOn: filter.genre == genre.value) {
                    $0.genre = $0.genre == genre.value ? nil : genre.value
                }
            }))
        }
        groups.append(Group(name: String(localized: "Decade"), choices: choices.decades.map { decade in
            Choice(key: "decade \(decade.value)", name: DiscoverCopy.decade(decade.value), count: decade.count, isOn: filter.decade == decade.value) {
                $0.decade = $0.decade == decade.value ? nil : decade.value
            }
        }))
        groups.append(Group(name: String(localized: "Kind"), choices: choices.kinds.map { kind in
            Choice(key: "kind \(kind.value)", name: DiscoverCopy.kind(kind.value), count: kind.count, isOn: filter.kind == kind.value) { $0.kind = $0.kind == kind.value ? nil : kind.value }
        }))
        return groups
    }

    private func change(_ change: (inout Discover.Filter) -> Void) {
        var filter = filter
        change(&filter)
        onChoose?(filter)
    }

    @objc private func ownedPressed() {
        change { $0.hidesOwned = ownedSwitch.state == .on }
    }

    override func layout() {
        super.layout()
        if contentView.bounds.width != laid { lay() }
    }

    /// Puts every group under the one before it. A row that stays keeps the keys it has.
    private func lay() {
        laid = contentView.bounds.width
        guard laid > 0 else { return }
        var y: CGFloat = 2
        clear.isHidden = filter.count == 0
        if filter.count > 0 {
            put(clear, 0, y, clear.fittingSize)
            y += clear.fittingSize.height + 10
        }
        let toggle = ownedSwitch.fittingSize
        let tall = MacDiscoverText.height(ownedLabel.font)
        put(ownedLabel, 0, y + (Self.switchHeight - tall) / 2, CGSize(width: laid - toggle.width - 8, height: tall))
        put(ownedSwitch, laid - toggle.width - 4, y + (Self.switchHeight - toggle.height) / 2, toggle)
        y += Self.switchHeight
        var kept: [String: MacDiscoverChoiceRow] = [:]
        order = []
        var named: Set<String> = []
        for group in groups { y = lay(group, from: y + 18, &kept, &named) }
        for (key, row) in rows where kept[key] == nil { row.removeFromSuperview() }
        rows = kept
        for (name, heading) in headings { heading.isHidden = !groups.contains { $0.name == name } }
        for (name, fold) in folds { fold.isHidden = !named.contains(name) }
        document.setFrameSize(NSSize(width: laid, height: y + 20))
    }

    private func lay(_ group: Group, from top: CGFloat, _ kept: inout [String: MacDiscoverChoiceRow], _ folded: inout Set<String>) -> CGFloat {
        let heading = headings[group.name] ?? MacDiscoverText.label(13, .bold)
        if headings[group.name] == nil {
            heading.stringValue = group.name
            headings[group.name] = heading
            document.addSubview(heading)
        }
        let tall = MacDiscoverText.height(heading.font)
        put(heading, 0, top, CGSize(width: laid, height: tall))
        var y = top + tall + 5
        let isOpen = opened.contains(group.name) || group.choices.count <= Self.fewest + 1
        for (place, choice) in group.choices.enumerated() where isOpen || place < Self.fewest || choice.isOn {
            let row = rows[choice.key] ?? makeRow()
            row.show(choice.name, choice.count, isOn: choice.isOn)
            row.onClick = { [weak self] in self?.change(choice.change) }
            row.onStep = { [weak self] step in self?.walk(step, from: choice.key) }
            put(row, 0, y, CGSize(width: laid, height: Self.rowHeight))
            kept[choice.key] = row
            order.append(choice.key)
            y += Self.rowHeight
        }
        guard !isOpen else { return y }
        folded.insert(group.name)
        let fold = folds[group.name] ?? makeFold(group.name)
        put(fold, 0, y + 4, fold.fittingSize)
        return y + 4 + fold.fittingSize.height
    }

    private func makeRow() -> MacDiscoverChoiceRow {
        let row = MacDiscoverChoiceRow()
        document.addSubview(row)
        return row
    }

    private func makeFold(_ name: String) -> MacHomeLinkButton {
        let fold = MacHomeLinkButton(title: String(localized: "Show All"))
        fold.onClick = { [weak self] in
            self?.opened.insert(name)
            self?.lay()
        }
        folds[name] = fold
        document.addSubview(fold)
        return fold
    }

    private func put(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ size: CGSize) {
        let x = userInterfaceLayoutDirection == .rightToLeft ? laid - x - size.width : x
        if let label = view as? NSTextField {
            label.place(x: x, y: y, width: size.width, height: size.height)
        } else {
            view.frame = NSRect(x: x, y: y, width: size.width, height: size.height)
        }
    }

    private func walk(_ step: MacDiscoverTile.Step, from key: String) {
        guard step == .up || step == .down, let place = order.firstIndex(of: key) else { return }
        let next = place + (step == .up ? -1 : 1)
        guard order.indices.contains(next), let row = rows[order[next]] else { return }
        row.scrollToVisible(row.bounds.insetBy(dx: 0, dy: -8))
        window?.makeFirstResponder(row)
    }
}

/// A choice of a filter with how many albums it would leave.
private final class MacDiscoverChoiceRow: MacDiscoverTile {

    private let mark = NSImageView()
    private let label = MacDiscoverText.label(13, .regular)
    private let number = MacDiscoverText.label(12, .regular, .secondaryLabelColor)
    private var isOn = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        mark.imageScaling = .scaleNone
        number.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        for view in [mark, label, number] {
            view.setAccessibilityElement(false)
            addSubview(view)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var ringRadius: CGFloat { 7 }

    func show(_ name: String, _ count: Int?, isOn: Bool) {
        self.isOn = isOn
        label.stringValue = name
        label.font = .systemFont(ofSize: 13, weight: isOn ? .semibold : .regular)
        number.stringValue = count?.formatted() ?? ""
        mark.image = MacSymbolImage.configured(isOn ? "checkmark.circle.fill" : "circle", pointSize: 13, weight: .medium)
        mark.contentTintColor = isOn ? .flaccyAccent : .tertiaryLabelColor
        setAccessibilityLabel(count.map { "\(name), \(DiscoverCopy.albums($0))" } ?? name)
        setAccessibilityValue(isOn ? 1 : 0)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let isReversed = userInterfaceLayoutDirection == .rightToLeft
        func put(_ x: CGFloat, _ width: CGFloat) -> CGFloat { isReversed ? bounds.width - x - width : x }
        mark.frame = NSRect(x: put(2, 18), y: (bounds.height - 18) / 2, width: 18, height: 18)
        let count = number.stringValue.isEmpty ? 0 : MacDiscoverText.width(of: number)
        let (tall, low) = (MacDiscoverText.height(label.font), MacDiscoverText.height(number.font))
        let words = bounds.width - 28 - count - 14
        label.place(x: put(28, words), y: (bounds.height - tall) / 2, width: words, height: tall)
        number.place(x: put(bounds.width - count - 8, count), y: (bounds.height - low) / 2, width: count, height: low)
    }

    override func stateDidChange() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = isHovered ? MacColors.fill(isPressed ? 0.16 : 0.08, light: isPressed ? 0.12 : 0.05).cgColor : nil
        }
    }
}

/// The filters in a popover, for a window without room for their column.
final class MacDiscoverFiltersViewController: NSViewController {

    private static let size: (width: CGFloat, most: CGFloat) = (272, 560)
    private let model: DiscoverWallModel
    private let filters = MacDiscoverFiltersView()
    var onChoose: ((Discover.Filter) -> Void)? {
        get { filters.onChoose }
        set { filters.onChoose = newValue }
    }

    init(_ model: DiscoverWallModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = FlippedView(frame: NSRect(x: 0, y: 0, width: Self.size.width, height: Self.size.most))
        view.addSubview(filters)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        filters.frame = view.bounds.insetBy(dx: 16, dy: 14)
        filters.layoutSubtreeIfNeeded()
        render()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        filters.frame = view.bounds.insetBy(dx: 16, dy: 14)
    }

    /// Shows the choices as they stand now.
    func render() {
        guard isViewLoaded else { return }
        filters.show(model)
        preferredContentSize = NSSize(width: Self.size.width, height: min(filters.wholeHeight + 28, Self.size.most))
    }
}
