import FlaccyCore
import UIKit

/// One rule of the smart playlist editor: what it looks at and how on the first line, with a remove button, and the
/// text, number, range or period it compares against on the second. A yes-or-no rule has no second line.
final class SmartRuleCell: UITableViewCell {

    static let reuseID = "SmartRuleCell"

    var onField: ((SmartField) -> Void)?
    var onOperator: ((SmartOperator) -> Void)?
    var onUnit: ((SmartDateUnit) -> Void)?
    var onText: ((String) -> Void)?
    var onNumber: ((String) -> Void)?
    var onUpper: ((String) -> Void)?
    var onRemove: (() -> Void)?

    private let topRow = UIStackView()
    private let menus = UIStackView()
    private let valueRow = UIStackView()
    private let stack = UIStackView()
    private let removeButton = UIButton(type: .system)
    private let textField = UITextField()
    private let numberField = SmartRuleCell.numberField(text: "", label: "")
    private let upperField = SmartRuleCell.numberField(text: "", label: "")
    private let toLabel = UILabel()
    private lazy var equalEnds = numberField.widthAnchor.constraint(equalTo: upperField.widthAnchor)
    private var fieldButton = UIButton()
    private var operatorButton = UIButton()
    private var unitButton = UIButton()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none

        removeButton.setImage(UIImage(systemName: "minus.circle.fill"), for: .normal)
        removeButton.tintColor = .systemRed
        removeButton.accessibilityLabel = SmartPlaylistCopy.removeRule
        removeButton.setContentHuggingPriority(.required, for: .horizontal)
        removeButton.addAction(UIAction { [weak self] _ in self?.onRemove?() }, for: .touchUpInside)
        NSLayoutConstraint.activate([
            removeButton.widthAnchor.constraint(equalToConstant: 32),
            removeButton.heightAnchor.constraint(equalToConstant: 32),
        ])

        textField.borderStyle = .roundedRect
        textField.font = .preferredFont(forTextStyle: .body)
        textField.adjustsFontForContentSizeCategory = true
        textField.placeholder = SmartPlaylistCopy.textPlaceholder
        textField.clearButtonMode = .whileEditing
        textField.autocorrectionType = .no
        textField.returnKeyType = .done
        textField.addAction(UIAction { [weak self] _ in self?.onText?(self?.textField.text ?? "") }, for: .editingChanged)
        textField.addAction(UIAction { [weak self] _ in self?.textField.resignFirstResponder() }, for: .editingDidEndOnExit)
        numberField.addAction(UIAction { [weak self] _ in self?.onNumber?(self?.numberField.text ?? "") }, for: .editingChanged)
        upperField.addAction(UIAction { [weak self] _ in self?.onUpper?(self?.upperField.text ?? "") }, for: .editingChanged)

        toLabel.text = SmartPlaylistCopy.to
        toLabel.font = .preferredFont(forTextStyle: .body)
        toLabel.adjustsFontForContentSizeCategory = true
        toLabel.textColor = .flaccySecondaryLabel
        toLabel.keepOwnWidth()

        topRow.spacing = 8
        topRow.alignment = .center
        valueRow.spacing = 8
        valueRow.alignment = .center
        stack.axis = .vertical
        stack.spacing = 8
        stack.addArrangedSubview(topRow)
        stack.addArrangedSubview(valueRow)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: margins.topAnchor),
            stack.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// A box for a whole number, sized for six digits. It asks for the width of its placeholder and gives that up before
    /// the menu beside it has to cut its word.
    static func numberField(text: String, label: String) -> UITextField {
        let field = UITextField()
        field.text = text
        field.borderStyle = .roundedRect
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.keyboardType = .numberPad
        field.textAlignment = .center
        field.placeholder = SmartPlaylistCopy.numberPlaceholder
        field.accessibilityLabel = label
        field.setContentHuggingPriority(.required, for: .horizontal)
        field.setContentCompressionResistancePriority(.init(UILayoutPriority.defaultLow.rawValue - 1), for: .horizontal)
        field.widthAnchor.constraint(greaterThanOrEqualToConstant: 84).isActive = true
        return field
    }

    /// Shows `row`, the `position`th rule of the form.
    func configure(row: SmartPlaylistForm.Row, position: Int, canRemove: Bool) {
        fieldButton.removeFromSuperview()
        operatorButton.removeFromSuperview()
        unitButton.removeFromSuperview()
        fieldButton = SmartPlaylistEditorViewController.menuButton(
            options: SmartField.allCases.map { field in
                (SmartPlaylistCopy.field(field), field == row.field, { [weak self] in self?.onField?(field) })
            },
            style: .gray()
        )
        operatorButton = SmartPlaylistEditorViewController.menuButton(
            options: row.field.operators.map { op in
                (SmartPlaylistCopy.op(op), op == row.op, { [weak self] in self?.onOperator?(op) })
            },
            style: .plain()
        )
        unitButton = SmartPlaylistEditorViewController.menuButton(
            options: SmartDateUnit.allCases.map { unit in
                (SmartPlaylistCopy.unit(unit), unit == row.unit, { [weak self] in self?.onUnit?(unit) })
            },
            style: .gray(), oneWord: true
        )
        let rule = position + 1
        fieldButton.accessibilityIdentifier = "smartPlaylist.rule\(rule).field"
        operatorButton.accessibilityIdentifier = "smartPlaylist.rule\(rule).operator"
        unitButton.accessibilityIdentifier = "smartPlaylist.rule\(rule).unit"
        textField.accessibilityIdentifier = "smartPlaylist.rule\(rule).text"
        numberField.accessibilityIdentifier = "smartPlaylist.rule\(rule).number"
        upperField.accessibilityIdentifier = "smartPlaylist.rule\(rule).upper"
        textField.accessibilityLabel = SmartPlaylistCopy.field(row.field)
        numberField.accessibilityLabel = SmartPlaylistCopy.field(row.field)
        upperField.accessibilityLabel = SmartPlaylistCopy.field(row.field)

        equalEnds.isActive = false
        for view in topRow.arrangedSubviews + menus.arrangedSubviews + valueRow.arrangedSubviews { view.removeFromSuperview() }
        menus.addArrangedSubview(fieldButton)
        menus.addArrangedSubview(operatorButton)
        topRow.addArrangedSubview(menus)
        topRow.addArrangedSubview(UIView())
        if canRemove { topRow.addArrangedSubview(removeButton) }

        if textField.text != row.text { textField.text = row.text }
        if numberField.text != row.number { numberField.text = row.number }
        if upperField.text != row.upper { upperField.text = row.upper }
        switch row.shows {
        case .text:
            valueRow.addArrangedSubview(textField)
        case .number:
            valueRow.addArrangedSubview(numberField)
            valueRow.addArrangedSubview(UIView())
        case .range:
            valueRow.addArrangedSubview(numberField)
            valueRow.addArrangedSubview(toLabel)
            valueRow.addArrangedSubview(upperField)
            valueRow.addArrangedSubview(UIView())
            equalEnds.isActive = true
        case .period:
            valueRow.addArrangedSubview(numberField)
            valueRow.addArrangedSubview(unitButton)
            valueRow.addArrangedSubview(UIView())
        case .nothing:
            break
        }
        valueRow.isHidden = row.shows == .nothing
    }

    /// The two menus go below one another where the words of both are too long for one line, and always at the
    /// accessibility text sizes, where a title that may wrap says it is content with half a word's width.
    override func systemLayoutSizeFitting(
        _ targetSize: CGSize, withHorizontalFittingPriority horizontal: UILayoutPriority, verticalFittingPriority vertical: UILayoutPriority
    ) -> CGSize {
        let margins = contentView.layoutMargins
        let room = targetSize.width - margins.left - margins.right - (removeButton.superview == nil ? 0 : 32 + topRow.spacing)
        let wanted = fieldButton.intrinsicContentSize.width + operatorButton.intrinsicContentSize.width
        let readsLarge = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        menus.stand(sideBySide: !readsLarge && wanted + 18 <= room, apart: 8)
        return super.systemLayoutSizeFitting(targetSize, withHorizontalFittingPriority: horizontal, verticalFittingPriority: vertical)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        textField.text = nil
        numberField.text = nil
        upperField.text = nil
    }
}
