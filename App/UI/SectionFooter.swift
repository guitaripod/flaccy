import UIKit

/// The words under a section of a table, set over the whole width of its rows.
///
/// A table's own footer, and one with a `UIListContentConfiguration` too, makes its label only as wide as UIKit measures
/// the widest line. For one long text in two hundred, in German and Russian, that is a few points too little: the words
/// then need one line more than the footer has room for and end in "\u{2026}".
nonisolated struct SectionFooterContent: UIContentConfiguration {
    var text: String?
    var color: UIColor = .flaccySecondaryLabel

    @MainActor
    func makeContentView() -> any UIView & UIContentView { SectionFooterContentView(self) }

    func updated(for state: any UIConfigurationState) -> SectionFooterContent { self }
}

private final class SectionFooterContentView: UIView, UIContentView {

    private let label = UILabel()

    var configuration: any UIContentConfiguration {
        didSet { apply() }
    }

    init(_ content: SectionFooterContent) {
        configuration = content
        super.init(frame: .zero)
        preservesSuperviewLayoutMargins = true
        let system = UIListContentConfiguration.groupedFooter()
        label.font = system.textProperties.font
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
            label.topAnchor.constraint(equalTo: topAnchor, constant: system.directionalLayoutMargins.top),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -system.directionalLayoutMargins.bottom),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let content = configuration as? SectionFooterContent else { return }
        label.text = content.text
        label.textColor = content.color
    }
}

extension UITableView {

    private static let sectionFooterID = "SectionFooter"

    /// The footer of `section` with the words `titleForFooterInSection` gives, or nothing where it has none.
    func sectionFooter(_ section: Int) -> UIView? {
        guard let text = dataSource?.tableView?(self, titleForFooterInSection: section), !text.isEmpty else { return nil }
        let footer = dequeueReusableHeaderFooterView(withIdentifier: Self.sectionFooterID)
            ?? UITableViewHeaderFooterView(reuseIdentifier: Self.sectionFooterID)
        footer.contentConfiguration = SectionFooterContent(text: text)
        return footer
    }
}
