import UIKit

/// What a screen says when it has nothing to show: a symbol, what happened, what to do, and the buttons that do it.
final class TVStatusView: UIView {

    struct Action {
        let title: String
        var symbol: String?
        let run: () -> Void
    }

    private static let widestText: CGFloat = 1100

    private let icon = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let titleLabel = UILabel.tv(font: TVFont.title, lines: 0, alignment: .center)
    private let bodyLabel = UILabel.tv(font: TVFont.body, color: TVColor.secondInk, lines: 0, alignment: .center)
    private let buttons = TVButtonRow(spacing: 36)

    override init(frame: CGRect) {
        super.init(frame: frame)
        icon.contentMode = .scaleAspectFit
        icon.tintColor = TVColor.secondInk
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 96, weight: .light)
        let column = UIStackView.tv(.vertical, spacing: 22, alignment: .center, [icon, spinner, titleLabel, bodyLabel, buttons])
        column.setCustomSpacing(34, after: icon)
        column.setCustomSpacing(34, after: spinner)
        column.setCustomSpacing(48, after: bodyLabel)
        add(column)
        NSLayoutConstraint.activate([
            column.centerXAnchor.constraint(equalTo: centerXAnchor),
            column.centerYAnchor.constraint(equalTo: centerYAnchor),
            column.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            titleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: Self.widestText),
            bodyLabel.widthAnchor.constraint(lessThanOrEqualToConstant: Self.widestText),
            column.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        buttons.first.map { [$0] } ?? []
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        buttons.room = min(bounds.width, TVMetrics.room)
    }

    /// Without a symbol the view is waiting, and turns a spinner instead.
    func show(symbol: String?, title: String, body: String?, actions: [Action] = []) {
        icon.image = symbol.flatMap { UIImage(systemName: $0) }
        icon.isHidden = symbol == nil
        if symbol == nil { spinner.startAnimating() } else { spinner.stopAnimating() }
        titleLabel.text = title
        bodyLabel.text = body
        bodyLabel.isHidden = body?.isEmpty ?? true
        buttons.show(actions)
        buttons.isHidden = actions.isEmpty
    }
}
