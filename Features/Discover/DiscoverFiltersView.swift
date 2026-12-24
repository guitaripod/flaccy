import FlaccyCore
import MidgarUI
import UIKit

/// The filters of a wall: what is left out, the least the critics must have given, and the genre, the decade and the kind,
/// each choice with how many albums it would leave.
final class DiscoverFiltersView: UIScrollView {

    private static let fewest = 8

    private let column = UIStackView()
    private var filter = Discover.Filter()
    private var opened: Set<String> = []
    private var model: DiscoverWallModel?
    var onChoose: ((Discover.Filter) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        alwaysBounceVertical = true
        showsVerticalScrollIndicator = false
        column.axis = .vertical
        column.spacing = 4
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor, constant: 8), column.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor, constant: -40),
            column.leadingAnchor.constraint(equalTo: frameLayoutGuide.leadingAnchor), column.trailingAnchor.constraint(equalTo: frameLayoutGuide.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ model: DiscoverWallModel) {
        self.model = model
        filter = model.filter
        column.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if filter.count > 0 { column.addArrangedSubview(clearButton()) }
        column.addArrangedSubview(ownedSwitch())
        group(String(localized: "Critics"), Discover.Filter.scores.map { score in
            Choice(name: String(localized: "\(score) and up"), count: nil, isOn: filter.score == score) { $0.score = $0.score == score ? 0 : score }
        })
        let choices = model.choices
        group(String(localized: "Genre"), choices.families.map { family in
            Choice(name: DiscoverCopy.family(family.value), count: family.count, isOn: filter.family == family.value) { filter in
                filter.family = filter.family == family.value ? nil : family.value
                filter.genre = nil
            }
        })
        if filter.family != nil, let world = model.world {
            group(String(localized: "Style"), choices.genres.map { genre in
                Choice(name: world.catalog.genres[genre.value].name, count: genre.count, isOn: filter.genre == genre.value) { $0.genre = $0.genre == genre.value ? nil : genre.value }
            })
        }
        group(String(localized: "Decade"), choices.decades.map { decade in
            Choice(name: DiscoverCopy.decade(decade.value), count: decade.count, isOn: filter.decade == decade.value) { $0.decade = $0.decade == decade.value ? nil : decade.value }
        })
        group(String(localized: "Kind"), choices.kinds.map { kind in
            Choice(name: DiscoverCopy.kind(kind.value), count: kind.count, isOn: filter.kind == kind.value) { $0.kind = $0.kind == kind.value ? nil : kind.value }
        })
    }

    private struct Choice {
        let name: String
        let count: Int?
        let isOn: Bool
        let change: (inout Discover.Filter) -> Void
    }

    private func change(_ change: (inout Discover.Filter) -> Void) {
        var filter = filter
        change(&filter)
        onChoose?(filter)
    }

    /// A named group of choices, the first eight of a long one until the rest are asked for.
    private func group(_ name: String, _ choices: [Choice]) {
        guard choices.count > 1 || choices.contains(where: \.isOn) else { return }
        let heading = UILabel()
        heading.text = name
        heading.font = .scaled(.headline, size: 17, weight: .bold, maxSize: 25)
        heading.adjustsFontForContentSizeCategory = true
        heading.accessibilityTraits = .header
        if let above = column.arrangedSubviews.last { column.setCustomSpacing(22, after: above) }
        column.addArrangedSubview(heading)
        column.setCustomSpacing(6, after: heading)
        let isOpen = opened.contains(name) || choices.count <= Self.fewest + 1
        let shown = isOpen ? choices : choices.enumerated().filter { $0.offset < Self.fewest || $0.element.isOn }.map(\.element)
        for choice in shown {
            let row = DiscoverChoiceRow(name: choice.name, count: choice.count, isOn: choice.isOn)
            row.addAction(UIAction { [weak self] _ in self?.change(choice.change) }, for: .touchUpInside)
            column.addArrangedSubview(row)
        }
        guard !isOpen else { return }
        let more = UIButton(configuration: .plain(), primaryAction: UIAction(title: String(localized: "Show All")) { [weak self] _ in
            guard let self, let model else { return }
            opened.insert(name)
            show(model)
        })
        more.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0)
        more.contentHorizontalAlignment = .leading
        column.addArrangedSubview(more)
    }

    private func clearButton() -> UIView {
        let button = UIButton(configuration: .plain(), primaryAction: UIAction(title: String(localized: "Clear Filters")) { [weak self] _ in self?.onChoose?(Discover.Filter()) })
        button.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0)
        button.contentHorizontalAlignment = .leading
        return button
    }

    private func ownedSwitch() -> UIView {
        let label = UILabel()
        label.text = String(localized: "Hide What I Own")
        label.font = .scaled(.body, size: 16, weight: .regular, maxSize: 24)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        let toggle = UISwitch()
        toggle.isOn = filter.hidesOwned
        toggle.accessibilityLabel = label.text
        toggle.setContentHuggingPriority(.required, for: .horizontal)
        toggle.setContentCompressionResistancePriority(.required, for: .horizontal)
        toggle.addAction(UIAction { [weak self, weak toggle] _ in
            guard let toggle else { return }
            self?.change { $0.hidesOwned = toggle.isOn }
        }, for: .valueChanged)
        let row = UIStackView(arrangedSubviews: [label, toggle])
        row.alignment = .center
        row.spacing = 8
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return row
    }
}

/// A choice of a filter with how many albums it would leave.
private final class DiscoverChoiceRow: UIControl {

    init(name: String, count: Int?, isOn: Bool) {
        super.init(frame: .zero)
        let mark = UIImageView(image: UIImage(systemName: isOn ? "checkmark.circle.fill" : "circle", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)))
        mark.tintColor = isOn ? .tintColor : .flaccyTertiaryLabel
        mark.setContentHuggingPriority(.required, for: .horizontal)
        mark.setContentCompressionResistancePriority(.required, for: .horizontal)
        let (label, number) = (UILabel(), UILabel())
        label.text = name
        label.font = .scaled(.body, size: 16, weight: isOn ? .semibold : .regular, maxSize: 24)
        number.text = count?.formatted()
        number.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedDigitSystemFont(ofSize: 14, weight: .regular), maximumPointSize: 21)
        number.textColor = .flaccySecondaryLabel
        number.setContentHuggingPriority(.required, for: .horizontal)
        number.setContentCompressionResistancePriority(.required, for: .horizontal)
        for one in [label, number] { one.adjustsFontForContentSizeCategory = true }
        let row = UIStackView(arrangedSubviews: [mark, label, number])
        row.spacing = 10
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor), row.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 4),
        ])
        highlightsUnderPointer(cornerRadius: 8)
        isAccessibilityElement = true
        accessibilityLabel = count.map { "\(name), \(DiscoverCopy.albums($0))" } ?? name
        accessibilityTraits = isOn ? [.button, .selected] : .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { midgarShowsPress(isHighlighted) }
    }
}

/// The filters in a sheet, for a window without room for their column.
final class DiscoverFiltersViewController: UIViewController {

    private let model: DiscoverWallModel
    private let filters = DiscoverFiltersView()
    var onChoose: ((Discover.Filter) -> Void)? {
        get { filters.onChoose }
        set { filters.onChoose = newValue }
    }

    init(_ model: DiscoverWallModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.setFittingTitle(String(localized: "Filters"))
        view.backgroundColor = .flaccyBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        filters.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(filters)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            filters.topAnchor.constraint(equalTo: view.topAnchor), filters.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            filters.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 20), filters.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -20),
        ])
        render()
    }

    /// Shows the choices as they stand now, with how many albums are left in place of the title.
    func render() {
        guard isViewLoaded else { return }
        navigationItem.setFittingTitle(DiscoverCopy.albums(model.cards.count))
        filters.show(model)
    }
}
