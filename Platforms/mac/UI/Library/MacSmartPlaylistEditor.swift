import AppKit
import FlaccyCore
import FlaccyEngine
import MidgarCore

/// The smart playlist editor on the Mac, as a sheet: a name, all or any of a list of rules, an optional limit, and a
/// live count of the songs the rules pick beside Cancel and Create (or Save). The rules live in `SmartPlaylistForm`.
final class MacSmartPlaylistEditor: NSViewController {

    var onSaved: ((Int64) -> Void)?

    private var form: SmartPlaylistForm
    private let initial: SmartPlaylistForm
    private let editingID: Int64?
    private let previewSeed = UInt64.random(in: .min ... .max)
    private let nameField = MacEditorTextField()
    private let matchRow = NSStackView()
    private let matchPopUp = MacEditorPopUp()
    private let rulesStack = NSStackView()
    private let limitCheck = NSButton(checkboxWithTitle: SmartPlaylistCopy.limitTo, target: nil, action: nil)
    private let limitCount = MacEditorTextField()
    private let limitUnit = MacEditorPopUp()
    private let limitBy = MacEditorPopUp()
    private let statusLabel = NSTextField(labelWithString: "")
    private let saveButton = NSButton()
    private var countTask: Task<Void, Never>?

    init(record: SmartPlaylistRecord?) {
        form = SmartPlaylistForm(name: record?.name ?? "", rules: record?.decodedRules)
        initial = form
        editingID = record?.id
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Opens the editor as a sheet on `window`: a new smart playlist, or `record`'s rules. `onSaved` gets the id.
    static func present(editing record: SmartPlaylistRecord? = nil, in window: NSWindow?, onSaved: ((Int64) -> Void)? = nil) {
        guard let presenter = window?.contentViewController else { return }
        let editor = MacSmartPlaylistEditor(record: record)
        editor.onSaved = onSaved
        presenter.presentAsSheet(editor)
    }

    override func loadView() {
        let title = NSTextField(labelWithString: editingID == nil ? SmartPlaylistCopy.newSmartPlaylist : SmartPlaylistCopy.editTitle)
        title.font = .systemFont(ofSize: 17, weight: .bold)

        nameField.stringValue = form.name
        nameField.placeholderString = SmartPlaylistCopy.namePlaceholder
        nameField.setAccessibilityIdentifier("smartPlaylist.name")
        nameField.onChange = { [weak self] text in
            self?.form.name = text
            self?.formChanged()
        }
        let nameRow = row([label(SmartPlaylistCopy.name), nameField])

        matchPopUp.setItems([SmartPlaylistCopy.matchAll, SmartPlaylistCopy.matchAny], selected: form.match == .all ? 0 : 1)
        matchPopUp.onSelect = { [weak self] index in
            self?.form.match = index == 0 ? .all : .any
            self?.formChanged()
        }
        matchRow.setViews([matchPopUp], in: .leading)

        rulesStack.orientation = .vertical
        rulesStack.alignment = .leading
        rulesStack.spacing = 8

        let addRule = NSButton(title: SmartPlaylistCopy.addRule, image: NSImage(systemSymbolName: "plus", accessibilityDescription: nil) ?? NSImage(),
                               target: self, action: #selector(addRuleClicked))
        addRule.imagePosition = .imageLeading
        addRule.bezelStyle = .rounded
        addRule.setAccessibilityIdentifier("smartPlaylist.addRule")

        limitCheck.state = form.limited ? .on : .off
        limitCheck.target = self
        limitCheck.action = #selector(limitToggled)
        limitCount.stringValue = form.limitCount
        limitCount.alignment = .center
        limitCount.widthAnchor.constraint(equalToConstant: 64).isActive = true
        limitCount.onChange = { [weak self] text in
            self?.form.limitCount = text
            self?.formChanged()
        }
        limitUnit.setItems(SmartLimitUnit.allCases.map(SmartPlaylistCopy.limitUnit), selected: SmartLimitUnit.allCases.firstIndex(of: form.limitUnit) ?? 0)
        limitUnit.onSelect = { [weak self] index in
            self?.form.limitUnit = SmartLimitUnit.allCases[index]
            self?.formChanged()
        }
        limitBy.setItems(SmartSelection.allCases.map(SmartPlaylistCopy.selection), selected: SmartSelection.allCases.firstIndex(of: form.limitBy) ?? 0)
        limitBy.onSelect = { [weak self] index in
            self?.form.limitBy = SmartSelection.allCases[index]
            self?.formChanged()
        }
        let limitRow = row([label(SmartPlaylistCopy.keep), limitCount, limitUnit, label(SmartPlaylistCopy.pickedBy), limitBy])

        let footnote = NSTextField(wrappingLabelWithString: SmartPlaylistCopy.rulesFooter + " " + SmartPlaylistCopy.deviceFooter)
        footnote.font = .systemFont(ofSize: 11)
        footnote.textColor = .secondaryLabelColor

        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setAccessibilityIdentifier("smartPlaylist.status")
        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(cancelClicked))
        cancel.keyEquivalent = "\u{1b}"
        saveButton.title = editingID == nil ? SmartPlaylistCopy.create : SmartPlaylistCopy.save
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        saveButton.target = self
        saveButton.action = #selector(saveClicked)
        saveButton.setAccessibilityIdentifier("smartPlaylist.save")
        let footer = row([statusLabel, spareRoom(), cancel, saveButton])

        let rulesTitle = label(SmartPlaylistCopy.rules)
        rulesTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        let limitTitle = label(SmartPlaylistCopy.limit)
        limitTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        let content = NSStackView(views: [
            title, nameRow, rulesTitle, matchRow, rulesStack, addRule, limitTitle, limitCheck, limitRow, footnote, footer,
        ])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 12
        content.setCustomSpacing(18, after: nameRow)
        content.setCustomSpacing(18, after: addRule)
        content.setCustomSpacing(18, after: footnote)
        content.edgeInsets = NSEdgeInsets(top: 20, left: 22, bottom: 18, right: 22)
        content.translatesAutoresizingMaskIntoConstraints = false
        for view in [footer, footnote, nameRow, rulesStack] {
            view.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -44).isActive = true
        }
        view = NSView()
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.topAnchor),
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            view.widthAnchor.constraint(equalToConstant: 640),
        ])
        rebuildRules()
        formChanged()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if form.name.isEmpty { view.window?.makeFirstResponder(nameField) }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        countTask?.cancel()
    }

    /// Lays the rules out again after one came, went or changed shape.
    private func rebuildRules() {
        matchRow.isHidden = form.rows.count < 2
        rulesStack.setViews(form.rows.enumerated().map { position, row in ruleRow(row, position: position) }, in: .top)
        rulesStack.arrangedSubviews.forEach { $0.widthAnchor.constraint(equalTo: rulesStack.widthAnchor).isActive = true }
        limitCount.isEnabled = form.limited
        limitUnit.isEnabled = form.limited
        limitBy.isEnabled = form.limited
    }

    /// One rule across the sheet's whole width: a text takes the room that is left, and numbers leave it empty, so the remove
    /// buttons of all rules stand under each other.
    private func ruleRow(_ rule: SmartPlaylistForm.Row, position: Int) -> NSView {
        let id = rule.id
        let number = position + 1
        let field = MacEditorPopUp()
        field.setItems(SmartField.allCases.map(SmartPlaylistCopy.field), selected: SmartField.allCases.firstIndex(of: rule.field) ?? 0)
        field.onSelect = { [weak self] index in self?.reshape { $0.setField(SmartField.allCases[index], row: id) } }
        field.setAccessibilityIdentifier("smartPlaylist.rule\(number).field")
        let operators = rule.field.operators
        let op = MacEditorPopUp()
        op.setItems(operators.map(SmartPlaylistCopy.op), selected: operators.firstIndex(of: rule.op) ?? 0)
        op.onSelect = { [weak self] index in self?.reshape { $0.setOperator(operators[index], row: id) } }
        op.setAccessibilityIdentifier("smartPlaylist.rule\(number).operator")

        var views: [NSView] = [field, op]
        switch rule.shows {
        case .text:
            let text = MacEditorTextField()
            text.stringValue = rule.text
            text.placeholderString = SmartPlaylistCopy.textPlaceholder
            text.setContentHuggingPriority(.init(1), for: .horizontal)
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            text.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
            text.setAccessibilityIdentifier("smartPlaylist.rule\(number).text")
            text.onChange = { [weak self] value in
                self?.form.setText(value, row: id)
                self?.formChanged()
            }
            views.append(text)
        case .number, .range, .period:
            let low = numberField(rule.number, identifier: "smartPlaylist.rule\(number).number") { [weak self] value in
                self?.form.setNumber(value, row: id)
                self?.formChanged()
            }
            views.append(low)
            if rule.shows == .range {
                views.append(label(SmartPlaylistCopy.to))
                views.append(numberField(rule.upper, identifier: "smartPlaylist.rule\(number).upper") { [weak self] value in
                    self?.form.setUpper(value, row: id)
                    self?.formChanged()
                })
            }
            if rule.shows == .period {
                let unit = MacEditorPopUp()
                unit.setItems(SmartDateUnit.allCases.map(SmartPlaylistCopy.unit), selected: SmartDateUnit.allCases.firstIndex(of: rule.unit) ?? 0)
                unit.onSelect = { [weak self] index in self?.reshape { $0.setUnit(SmartDateUnit.allCases[index], row: id) } }
                views.append(unit)
            }
        case .nothing:
            break
        }
        if rule.shows != .text { views.append(spareRoom()) }
        if form.canRemoveRows {
            let remove = MacEditorButton(symbol: "minus.circle.fill", label: SmartPlaylistCopy.removeRule) { [weak self] in
                self?.reshape { $0.removeRow(id: id) }
            }
            remove.contentTintColor = .systemRed
            views.append(remove)
        }
        return row(views)
    }

    private func numberField(_ value: String, identifier: String, onChange: @escaping (String) -> Void) -> NSTextField {
        let field = MacEditorTextField()
        field.stringValue = value
        field.placeholderString = SmartPlaylistCopy.numberPlaceholder
        field.alignment = .center
        field.widthAnchor.constraint(equalToConstant: 76).isActive = true
        field.setAccessibilityIdentifier(identifier)
        field.onChange = onChange
        return field
    }

    private func reshape(_ edit: (inout SmartPlaylistForm) -> Void) {
        edit(&form)
        rebuildRules()
        formChanged()
    }

    @objc private func addRuleClicked() {
        reshape { $0.addRow() }
    }

    @objc private func limitToggled() {
        form.limited = limitCheck.state == .on
        rebuildRules()
        formChanged()
    }

    private func formChanged() {
        saveButton.isEnabled = form.problem == nil && (editingID == nil || form != initial)
        countTask?.cancel()
        if let problem = form.problem, problem != .missingName {
            statusLabel.stringValue = SmartPlaylistCopy.problem(problem)
            return
        }
        var probe = form
        if probe.cleanedName.isEmpty { probe.name = "-" }
        guard let rules = probe.rules(newSeed: previewSeed) else { return }
        countTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            let songs = try? await Task.detached(priority: .userInitiated) {
                try DatabaseManager.shared.smartPlaylistSongs(rules: rules)
            }.value
            guard !Task.isCancelled, let self, let songs else { return }
            self.statusLabel.stringValue = SmartPlaylistCopy.size(songs: songs.fileURLs.count, seconds: songs.seconds)
        }
    }

    @objc private func saveClicked() {
        guard form.problem == nil else { return }
        do {
            guard let id = try SmartPlaylistLibrary.save(form, over: editingID) else { return }
            let onSaved = onSaved
            dismiss(nil)
            onSaved?(id)
        } catch {
            MidgarLog.error("Smart playlist could not be saved: \(error.localizedDescription)", category: .database)
            MacToast.show(SmartPlaylistCopy.saveFailed(form.cleanedName), style: .error, in: view.window)
        }
    }

    @objc private func cancelClicked() {
        dismiss(nil)
    }

    private func label(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.setContentHuggingPriority(.required, for: .horizontal)
        return label
    }

    /// An empty view that takes whatever room a row has left.
    private func spareRoom() -> NSView {
        let view = NSView()
        view.setContentHuggingPriority(.init(1), for: .horizontal)
        return view
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        return row
    }
}

/// A text field that reports every keystroke.
final class MacEditorTextField: NSTextField {

    var onChange: ((String) -> Void)?

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        onChange?(stringValue)
    }
}

/// A pop-up button that reports the index picked.
final class MacEditorPopUp: NSPopUpButton {

    var onSelect: ((Int) -> Void)?

    init() {
        super.init(frame: .zero, pullsDown: false)
        target = self
        action = #selector(picked)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setItems(_ titles: [String], selected: Int) {
        removeAllItems()
        addItems(withTitles: titles)
        selectItem(at: selected)
    }

    @objc private func picked() {
        onSelect?(indexOfSelectedItem)
    }
}

/// A borderless symbol button that runs a closure.
final class MacEditorButton: NSButton {

    private let handler: () -> Void

    init(symbol: String, label: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        isBordered = false
        setAccessibilityLabel(label)
        target = self
        action = #selector(clicked)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func clicked() {
        handler()
    }
}
