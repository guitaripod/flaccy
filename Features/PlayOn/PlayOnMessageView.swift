import UIKit

/// What the sheet says when Play On cannot list devices yet: a title, a sentence, and the one thing to do about it.
final class PlayOnMessageView: UIView {

    var onAction: (() -> Void)?
    private let titleLabel = UILabel()
    private let bodyLabel = UILabel()
    private let button = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .flaccySecondaryGroupedBackground
        layer.cornerRadius = 18
        layer.cornerCurve = .continuous

        let symbol = UIImageView(image: UIImage(systemName: PlayOnCopy.buttonSymbol))
        symbol.tintColor = .tintColor
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 30, weight: .medium)
        symbol.contentMode = .scaleAspectFit

        titleLabel.font = .scaled(.headline, size: 17, weight: .semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        bodyLabel.font = .scaled(.subheadline, size: 15, weight: .regular)
        bodyLabel.textColor = .flaccySecondaryLabel
        bodyLabel.adjustsFontForContentSizeCategory = true
        bodyLabel.textAlignment = .center
        bodyLabel.numberOfLines = 0

        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .capsule
        button.configuration = configuration
        button.addAction(UIAction { [weak self] _ in self?.onAction?() }, for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [symbol, spinner, titleLabel, bodyLabel, button])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.setCustomSpacing(16, after: bodyLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -24),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(title: String, body: String?, action: String?, busy: Bool) {
        titleLabel.text = title
        bodyLabel.text = body
        bodyLabel.isHidden = body == nil
        button.isHidden = action == nil
        button.configuration?.title = action
        if busy { spinner.startAnimating() } else { spinner.stopAnimating() }
        spinner.isHidden = !busy
    }
}
