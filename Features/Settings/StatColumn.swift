import UIKit

/// One column of a dashboard on a dark stage: a bold count over a letterspaced caption.
final class StatColumn: UIView {

    private let valueLabel = UILabel()
    private let captionLabel = UILabel()
    private var caption = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        valueLabel.font = .scaled(.title2, size: 22, weight: .bold, maxSize: 30)
        valueLabel.textColor = .white
        valueLabel.textAlignment = .center
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.adjustsFontSizeToFitWidth = true
        valueLabel.minimumScaleFactor = 0.7

        captionLabel.textAlignment = .center
        captionLabel.adjustsFontForContentSizeCategory = true
        captionLabel.adjustsFontSizeToFitWidth = true
        captionLabel.minimumScaleFactor = 0.6

        let stack = UIStackView(arrangedSubviews: [valueLabel, captionLabel])
        stack.axis = .vertical
        stack.spacing = 3
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(caption: String) {
        self.caption = caption
        captionLabel.attributedText = NSAttributedString(
            string: caption.localizedUppercase,
            attributes: [
                .font: UIFont.scaled(.caption2, size: 11, weight: .semibold, maxSize: 15),
                .foregroundColor: UIColor.white.withAlphaComponent(0.55),
                .kern: 1.3,
            ]
        )
    }

    func setValue(_ value: String) {
        valueLabel.text = value
        accessibilityLabel = "\(value) \(caption)"
    }
}
