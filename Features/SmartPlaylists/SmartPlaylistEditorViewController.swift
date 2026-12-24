import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// The smart playlist editor on the iPhone and iPad: a name, all or any of a list of rules, an optional limit, and a
/// live count of the songs the rules pick at the foot. Create (or Save) is enabled once the form names the playlist
/// and every rule reads; leaving with changes asks first. The rules live in `SmartPlaylistForm`.
final class SmartPlaylistEditorViewController: UITableViewController, UIAdaptivePresentationControllerDelegate {

    private enum Section: Int, CaseIterable {
        case name, rules, limit
    }

    private enum RuleRow: Equatable {
        case match
        case rule(Int)
        case add
    }

    private enum LimitRow {
        case toggle, amount, order
    }

    private var form: SmartPlaylistForm
    private let initial: SmartPlaylistForm
    private let editingID: Int64?
    private let onSaved: ((Int64) -> Void)?
    private let previewSeed = UInt64.random(in: .min ... .max)
    private let statusLabel = UILabel()
    private var saveButton: UIBarButtonItem!
    private var countTask: Task<Void, Never>?
    private var isSaving = false
    private let selection = UISelectionFeedbackGenerator()
    private let notification = UINotificationFeedbackGenerator()

    private init(record: SmartPlaylistRecord?, onSaved: ((Int64) -> Void)?) {
        form = SmartPlaylistForm(name: record?.name ?? "", rules: record?.decodedRules)
        initial = form
        editingID = record?.id
        self.onSaved = onSaved
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Opens the editor over `host`: a new smart playlist, or `record`'s rules. `onSaved` gets the playlist's id once
    /// the sheet has closed.
    static func present(editing record: SmartPlaylistRecord? = nil, from host: UIViewController, onSaved: ((Int64) -> Void)? = nil) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let controller = SmartPlaylistEditorViewController(record: record, onSaved: onSaved)
        let navigation = UINavigationController(rootViewController: controller)
        navigation.modalPresentationStyle = .formSheet
        navigation.presentationController?.delegate = controller
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        host.present(navigation, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.setFittingTitle(editingID == nil ? SmartPlaylistCopy.newSmartPlaylist : SmartPlaylistCopy.editRules)
        tableView.keyboardDismissMode = .interactive
        tableView.accessibilityIdentifier = "smartPlaylist.editor"
        tableView.register(SmartRuleCell.self, forCellReuseIdentifier: SmartRuleCell.reuseID)
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.cancelTapped() }
        )
        saveButton = UIBarButtonItem(
            title: editingID == nil ? SmartPlaylistCopy.create : SmartPlaylistCopy.save,
            primaryAction: UIAction { [weak self] _ in self?.saveTapped() }
        )
        saveButton.style = .done
        saveButton.accessibilityIdentifier = "smartPlaylist.save"
        navigationItem.rightBarButtonItem = saveButton
        installStatus()
        formChanged()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        selection.prepare()
        if form.name.isEmpty, let cell = tableView.cellForRow(at: IndexPath(row: 0, section: Section.name.rawValue)) as? SmartTextFieldCell {
            cell.field.becomeFirstResponder()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        countTask?.cancel()
    }

    /// The count of matching songs, or why the form cannot save, in the bar at the sheet's foot.
    private func installStatus() {
        statusLabel.font = .preferredFont(forTextStyle: .footnote)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textColor = .flaccySecondaryLabel
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 2
        statusLabel.accessibilityIdentifier = "smartPlaylist.status"
        toolbarItems = [.flexibleSpace(), UIBarButtonItem(customView: statusLabel), .flexibleSpace()]
        navigationController?.setToolbarHidden(false, animated: false)
    }

    private var ruleRows: [RuleRow] {
        (form.rows.count > 1 ? [.match] : []) + form.rows.map { .rule($0.id) } + [.add]
    }

    private var limitRows: [LimitRow] {
        form.limited ? [.toggle, .amount, .order] : [.toggle]
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .name: 1
        case .rules: ruleRows.count
        case .limit: limitRows.count
        case nil: 0
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section) {
        case .rules: SmartPlaylistCopy.rules
        case .limit: SmartPlaylistCopy.limit
        default: nil
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch Section(rawValue: section) {
        case .rules: SmartPlaylistCopy.rulesFooter
        case .limit: SmartPlaylistCopy.deviceFooter
        default: nil
        }
    }

    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        tableView.sectionFooter(section)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch Section(rawValue: indexPath.section) {
        case .name:
            return nameCell()
        case .rules:
            switch ruleRows[indexPath.row] {
            case .match: return matchCell()
            case .rule(let id): return ruleCell(id: id, at: indexPath)
            case .add: return addRuleCell()
            }
        case .limit:
            switch limitRows[indexPath.row] {
            case .toggle: return limitToggleCell()
            case .amount: return limitAmountCell()
            case .order: return limitOrderCell()
            }
        case nil:
            return UITableViewCell()
        }
    }

    override func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        Section(rawValue: indexPath.section) == .rules && ruleRows[indexPath.row] == .add
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard Section(rawValue: indexPath.section) == .rules, ruleRows[indexPath.row] == .add else { return }
        addRule()
    }

    private func nameCell() -> UITableViewCell {
        let cell = SmartTextFieldCell()
        cell.field.text = form.name
        cell.field.placeholder = SmartPlaylistCopy.namePlaceholder
        cell.field.accessibilityLabel = SmartPlaylistCopy.name
        cell.field.accessibilityIdentifier = "smartPlaylist.name"
        cell.field.autocapitalizationType = .words
        cell.field.returnKeyType = .done
        cell.onChange = { [weak self] text in
            self?.form.name = text
            self?.formChanged()
        }
        return cell
    }

    private func matchCell() -> UITableViewCell {
        let cell = UITableViewCell()
        cell.selectionStyle = .none
        let button = Self.menuButton(
            options: [
                (SmartPlaylistCopy.matchAll, form.match == .all, { [weak self] in self?.setMatch(.all) }),
                (SmartPlaylistCopy.matchAny, form.match == .any, { [weak self] in self?.setMatch(.any) }),
            ],
            style: .plain()
        )
        button.accessibilityIdentifier = "smartPlaylist.match"
        Self.embed(button, in: cell, leading: true)
        return cell
    }

    private func ruleCell(id: Int, at indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: SmartRuleCell.reuseID, for: indexPath) as! SmartRuleCell
        guard let position = form.rows.firstIndex(where: { $0.id == id }) else { return cell }
        cell.configure(row: form.rows[position], position: position, canRemove: form.canRemoveRows)
        cell.onField = { [weak self] field in self?.change(row: id) { $0.setField(field, row: id) } }
        cell.onOperator = { [weak self] op in self?.change(row: id) { $0.setOperator(op, row: id) } }
        cell.onUnit = { [weak self] unit in self?.change(row: id) { $0.setUnit(unit, row: id) } }
        cell.onText = { [weak self] text in
            self?.form.setText(text, row: id)
            self?.formChanged()
        }
        cell.onNumber = { [weak self] text in
            self?.form.setNumber(text, row: id)
            self?.formChanged()
        }
        cell.onUpper = { [weak self] text in
            self?.form.setUpper(text, row: id)
            self?.formChanged()
        }
        cell.onRemove = { [weak self] in self?.removeRule(id: id) }
        return cell
    }

    private func addRuleCell() -> UITableViewCell {
        let cell = UITableViewCell()
        var content = cell.defaultContentConfiguration()
        content.text = SmartPlaylistCopy.addRule
        content.textProperties.color = .tintColor
        content.image = UIImage(systemName: "plus.circle.fill")
        content.imageProperties.tintColor = .systemGreen
        cell.contentConfiguration = content
        cell.accessibilityTraits = .button
        cell.accessibilityIdentifier = "smartPlaylist.addRule"
        return cell
    }

    private func limitToggleCell() -> UITableViewCell {
        let cell = UITableViewCell()
        cell.selectionStyle = .none
        var content = cell.defaultContentConfiguration()
        content.text = SmartPlaylistCopy.limitTo
        content.textProperties.numberOfLines = 0
        cell.contentConfiguration = content
        let toggle = UISwitch()
        toggle.isOn = form.limited
        toggle.accessibilityIdentifier = "smartPlaylist.limit"
        toggle.addAction(UIAction { [weak self, weak toggle] _ in self?.setLimited(toggle?.isOn ?? false) }, for: .valueChanged)
        cell.accessoryView = toggle
        return cell
    }

    private func limitAmountCell() -> UITableViewCell {
        let cell = UITableViewCell()
        cell.selectionStyle = .none
        let label = Self.rowLabel(SmartPlaylistCopy.keep)
        let field = SmartRuleCell.numberField(text: form.limitCount, label: SmartPlaylistCopy.keep)
        field.accessibilityIdentifier = "smartPlaylist.limitCount"
        field.addAction(UIAction { [weak self, weak field] _ in
            self?.form.limitCount = field?.text ?? ""
            self?.formChanged()
        }, for: .editingChanged)
        let unit = Self.menuButton(
            options: SmartLimitUnit.allCases.map { unit in
                (SmartPlaylistCopy.limitUnit(unit), form.limitUnit == unit, { [weak self] in
                    self?.form.limitUnit = unit
                    self?.selection.selectionChanged()
                    self?.formChanged()
                })
            },
            style: .gray(), oneWord: true
        )
        let amount = UIStackView(arrangedSubviews: [field, unit])
        amount.spacing = 10
        amount.alignment = .center
        let row = UIStackView(arrangedSubviews: [label, UIView(), amount])
        row.stand(sideBySide: !traitCollection.preferredContentSizeCategory.isAccessibilityCategory, apart: 10)
        Self.embed(row, in: cell, leading: false)
        return cell
    }

    private func limitOrderCell() -> UITableViewCell {
        let order = Self.menuButton(
            options: SmartSelection.allCases.map { by in
                (SmartPlaylistCopy.selection(by), form.limitBy == by, { [weak self] in
                    self?.form.limitBy = by
                    self?.selection.selectionChanged()
                    self?.formChanged()
                })
            },
            style: .gray()
        )
        order.accessibilityIdentifier = "smartPlaylist.limitBy"
        let cell = SmartMenuCell(
            label: Self.rowLabel(SmartPlaylistCopy.pickedBy), menu: order, choices: SmartSelection.allCases.map(SmartPlaylistCopy.selection)
        )
        Self.embed(cell.row, in: cell, leading: false)
        return cell
    }

    private func setMatch(_ match: SmartPlaylistRules.Match) {
        form.match = match
        selection.selectionChanged()
        formChanged()
    }

    /// Applies a change that can reshape a rule's row (a new field or operator shows other boxes), then lets the
    /// table settle the row's height.
    private func change(row id: Int, _ edit: (inout SmartPlaylistForm) -> Void) {
        edit(&form)
        selection.selectionChanged()
        if let index = ruleRows.firstIndex(of: .rule(id)),
           let cell = tableView.cellForRow(at: IndexPath(row: index, section: Section.rules.rawValue)) as? SmartRuleCell,
           let position = form.rows.firstIndex(where: { $0.id == id }) {
            cell.configure(row: form.rows[position], position: position, canRemove: form.canRemoveRows)
        }
        tableView.performBatchUpdates(nil)
        formChanged()
    }

    private func addRule() {
        let before = ruleRows
        let id = form.addRow()
        selection.selectionChanged()
        let after = ruleRows
        let section = Section.rules.rawValue
        tableView.performBatchUpdates {
            var inserted = [IndexPath(row: after.firstIndex(of: .rule(id)) ?? after.count - 2, section: section)]
            if !before.contains(.match) { inserted.append(IndexPath(row: 0, section: section)) }
            tableView.insertRows(at: inserted, with: .automatic)
        }
        refreshRuleCells()
        formChanged()
        if let index = after.firstIndex(of: .rule(id)) {
            tableView.scrollToRow(at: IndexPath(row: index, section: section), at: .none, animated: true)
        }
    }

    private func removeRule(id: Int) {
        let before = ruleRows
        guard form.canRemoveRows, let index = before.firstIndex(of: .rule(id)) else { return }
        view.endEditing(true)
        form.removeRow(id: id)
        selection.selectionChanged()
        let section = Section.rules.rawValue
        tableView.performBatchUpdates {
            var removed = [IndexPath(row: index, section: section)]
            if !ruleRows.contains(.match) { removed.append(IndexPath(row: 0, section: section)) }
            tableView.deleteRows(at: removed, with: .automatic)
        }
        refreshRuleCells()
        formChanged()
    }

    /// Renumbers the rules on screen and shows or hides their remove buttons after one came or went.
    private func refreshRuleCells() {
        for case let cell as SmartRuleCell in tableView.visibleCells {
            guard let path = tableView.indexPath(for: cell), case .rule(let id) = ruleRows[path.row],
                  let position = form.rows.firstIndex(where: { $0.id == id }) else { continue }
            cell.configure(row: form.rows[position], position: position, canRemove: form.canRemoveRows)
        }
    }

    private func setLimited(_ limited: Bool) {
        guard form.limited != limited else { return }
        form.limited = limited
        selection.selectionChanged()
        let section = Section.limit.rawValue
        let paths = [IndexPath(row: 1, section: section), IndexPath(row: 2, section: section)]
        tableView.performBatchUpdates {
            if limited {
                tableView.insertRows(at: paths, with: .automatic)
            } else {
                tableView.deleteRows(at: paths, with: .automatic)
            }
        }
        formChanged()
    }

    private func formChanged() {
        let changed = form != initial
        isModalInPresentation = changed
        saveButton.isEnabled = !isSaving && form.problem == nil && (editingID == nil || changed)
        countTask?.cancel()
        if let problem = form.problem, problem != .missingName {
            show(status: SmartPlaylistCopy.problem(problem))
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
            self.show(status: SmartPlaylistCopy.size(songs: songs.fileURLs.count, seconds: songs.seconds))
        }
    }

    private func show(status: String) {
        statusLabel.text = status
        statusLabel.sizeToFit()
        statusLabel.frame.size.width = min(statusLabel.frame.width, view.bounds.width - 40)
    }

    private func saveTapped() {
        guard !isSaving, form.problem == nil else { return }
        view.endEditing(true)
        isSaving = true
        formChanged()
        do {
            guard let id = try SmartPlaylistLibrary.save(form, over: editingID) else {
                isSaving = false
                formChanged()
                return
            }
            notification.notificationOccurred(.success)
            let onSaved = onSaved
            dismiss(animated: true) { onSaved?(id) }
        } catch {
            MidgarLog.error("Smart playlist could not be saved: \(error.localizedDescription)", category: .database)
            isSaving = false
            formChanged()
            notification.notificationOccurred(.error)
            ToastView.show(SmartPlaylistCopy.saveFailed(form.cleanedName), in: view, style: .error)
        }
    }

    private func cancelTapped() {
        guard form != initial else {
            dismiss(animated: true)
            return
        }
        confirmDiscard()
    }

    func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
        confirmDiscard()
    }

    private func confirmDiscard() {
        notification.notificationOccurred(.warning)
        let alert = UIAlertController(title: TrackInfoCopy.discardQuestion, message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: TrackInfoCopy.discard, style: .destructive) { [weak self] _ in
            self?.dismiss(animated: true)
        })
        alert.addAction(UIAlertAction(title: TrackInfoCopy.keepEditing, style: .cancel))
        alert.popoverPresentationController?.barButtonItem = navigationItem.leftBarButtonItem
        present(alert, animated: true)
    }

    /// A pull-down button that names its current choice and swaps it from a menu. A long name is drawn smaller beside the
    /// row's own words before any of it is cut. At the accessibility text sizes it goes on to a second line, unless it is
    /// `oneWord`, which would be broken in the middle.
    static func menuButton(
        options: [(title: String, isOn: Bool, pick: () -> Void)], style: UIButton.Configuration, oneWord: Bool = false
    ) -> UIButton {
        let wraps = UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory && !oneWord
        var configuration = style
        configuration.cornerStyle = .capsule
        configuration.titleLineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 10)
        let button = UIButton(configuration: configuration)
        button.menu = UIMenu(children: options.map { option in
            let action = UIAction(title: option.title) { _ in option.pick() }
            action.state = option.isOn ? .on : .off
            return action
        })
        button.configurationUpdateHandler = { button in
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.titleLabel?.minimumScaleFactor = 0.75
        }
        button.showsMenuAsPrimaryAction = true
        button.changesSelectionAsPrimaryAction = true
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return button
    }

    private static func rowLabel(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }

    private static func embed(_ view: UIView, in cell: UITableViewCell, leading: Bool) {
        view.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(view)
        let margins = cell.contentView.layoutMarginsGuide
        var constraints = [
            view.topAnchor.constraint(equalTo: margins.topAnchor, constant: -2),
            view.bottomAnchor.constraint(equalTo: margins.bottomAnchor, constant: 2),
            view.leadingAnchor.constraint(equalTo: margins.leadingAnchor, constant: leading ? -12 : 0),
        ]
        constraints.append(leading
            ? view.trailingAnchor.constraint(lessThanOrEqualTo: margins.trailingAnchor)
            : view.trailingAnchor.constraint(equalTo: margins.trailingAnchor))
        NSLayoutConstraint.activate(constraints)
    }
}

/// A row that is one text field across the cell.
private final class SmartTextFieldCell: UITableViewCell {

    let field = UITextField()
    var onChange: ((String) -> Void)?

    init() {
        super.init(style: .default, reuseIdentifier: nil)
        selectionStyle = .none
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.clearButtonMode = .whileEditing
        field.translatesAutoresizingMaskIntoConstraints = false
        field.addAction(UIAction { [weak self] _ in self?.onChange?(self?.field.text ?? "") }, for: .editingChanged)
        field.addAction(UIAction { [weak self] _ in self?.field.resignFirstResponder() }, for: .editingDidEndOnExit)
        contentView.addSubview(field)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: margins.topAnchor),
            field.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
            field.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// A label with a menu at the end of its row, or below it in a language whose longest choice does not fit beside it, so
/// that picking another one never moves the row.
private final class SmartMenuCell: UITableViewCell {

    let row: UIStackView
    private let label: UILabel
    private let spacer = UIView()
    private let choices: [String]

    private static let menuChrome: CGFloat = 48
    private static let smallestChoice: CGFloat = 0.85

    init(label: UILabel, menu: UIButton, choices: [String]) {
        self.label = label
        self.choices = choices
        row = UIStackView(arrangedSubviews: [label, spacer, menu])
        super.init(style: .default, reuseIdentifier: nil)
        selectionStyle = .none
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func systemLayoutSizeFitting(
        _ targetSize: CGSize, withHorizontalFittingPriority horizontal: UILayoutPriority, verticalFittingPriority vertical: UILayoutPriority
    ) -> CGSize {
        arrange(in: targetSize.width - contentView.layoutMargins.left - contentView.layoutMargins.right)
        return super.systemLayoutSizeFitting(targetSize, withHorizontalFittingPriority: horizontal, verticalFittingPriority: vertical)
    }

    private func arrange(in width: CGFloat) {
        let font = ThemeTypography.drawn(.preferredFont(forTextStyle: .body))
        let widest = choices.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let fits = label.intrinsicContentSize.width + 20 + widest * Self.smallestChoice + Self.menuChrome <= width
        row.stand(sideBySide: fits, apart: 10)
        spacer.isHidden = !fits
    }
}

extension UIStackView {

    /// Puts the views on one line, `gap` apart, or below one another from the leading edge.
    func stand(sideBySide: Bool, apart gap: CGFloat) {
        axis = sideBySide ? .horizontal : .vertical
        alignment = sideBySide ? .center : .leading
        spacing = sideBySide ? gap : 6
    }
}
