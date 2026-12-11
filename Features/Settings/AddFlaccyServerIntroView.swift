import UIKit

/// The top of the Add Flaccy Server sheet when it opens on its own: what to run on the computer for a code, and a way into
/// the setup guide for a person who has no server yet.
final class AddFlaccyServerIntroView: UIView {

    /// The command that prints a code; never translated, so it is the same words the terminal knows.
    static let command = "flaccy-server enroll"

    /// The command as the label sets it: a non-breaking hyphen and space keep it on one line.
    private static let unbrokenCommand = command
        .replacingOccurrences(of: "-", with: "\u{2011}")
        .replacingOccurrences(of: " ", with: "\u{00A0}")

    var onSetUp: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth]
        let stack = UIStackView(arrangedSubviews: [makeGlyph(), makeTitle(), makeBody(), makeSetUpButton()])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.setCustomSpacing(14, after: stack.arrangedSubviews[0])
        stack.setCustomSpacing(4, after: stack.arrangedSubviews[2])
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: readableContentGuide.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: readableContentGuide.trailingAnchor, constant: -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func makeGlyph() -> UIView {
        let glyph = UIImageView(image: FlaccyServerHeroView.serverGlyph())
        glyph.isAccessibilityElement = false
        return glyph
    }

    private func makeTitle() -> UIView {
        let title = UILabel()
        title.text = String(localized: "Connect Your Flaccy Server")
        title.font = .scaled(.title2, size: 22, weight: .bold, maxSize: 30)
        title.textAlignment = .center
        title.numberOfLines = 0
        title.adjustsFontForContentSizeCategory = true
        title.accessibilityTraits = .header
        return title
    }

    private func makeBody() -> UIView {
        let body = UILabel()
        body.attributedText = Self.instructions()
        body.textColor = .flaccySecondaryLabel
        body.textAlignment = .center
        body.numberOfLines = 0
        body.adjustsFontForContentSizeCategory = true
        body.accessibilityIdentifier = "addFlaccyServer.intro"
        return body
    }

    private func makeSetUpButton() -> UIView {
        var configuration = UIButton.Configuration.plain()
        configuration.title = String(localized: "New to Flaccy Server? Set It Up")
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.scaled(.subheadline, size: 15, weight: .semibold, maxSize: 22)
            return attributes
        }
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in self?.onSetUp?() })
        button.accessibilityIdentifier = "addFlaccyServer.setUp"
        return button
    }

    /// The sentence on where a code comes from, with the command set in monospace so it reads as something to type.
    private static func instructions() -> NSAttributedString {
        let shown = unbrokenCommand
        let text = String(localized: "On the computer with your music, run \(shown), or choose Add a Device in Flaccy on a Mac. Then scan the code it shows.")
        let body = UIFont.scaled(.subheadline, size: 15, weight: .regular, maxSize: 22)
        let attributed = NSMutableAttributedString(string: text, attributes: [.font: body])
        let mono = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .monospacedSystemFont(ofSize: 14, weight: .semibold), maximumPointSize: 21
        )
        let range = (text as NSString).range(of: shown)
        if range.location != NSNotFound {
            attributed.addAttributes([.font: mono, .foregroundColor: UIColor.label], range: range)
        }
        return attributed
    }
}
