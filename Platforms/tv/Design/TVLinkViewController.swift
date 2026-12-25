import UIKit

/// A page of the web, for a TV that has no browser: a code for the phone's camera and the address in words.
final class TVLinkViewController: UIViewController {

    private let words: String
    private let url: URL

    init(title: String, url: URL) {
        words = title
        self.url = url
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .blurOverFullScreen
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        let heading = UILabel.tv(words, font: TVFont.title, alignment: .center)
        heading.accessibilityTraits = .header
        let code = TVQRCodeView(url: url, side: 420, caption: String(localized: "Point your phone’s camera at the code to open the page there."))
        let done = TVButton(String(localized: "Done"), symbol: nil, style: .prominent) { [weak self] in self?.dismiss(animated: true) }
        let column = UIStackView.tv(.vertical, spacing: 44, alignment: .center, [heading, code, done])
        view.add(column)
        NSLayoutConstraint.activate([
            column.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            column.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }
}
