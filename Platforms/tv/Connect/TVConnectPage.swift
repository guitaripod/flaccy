import FlaccyCore
import UIKit

/// The pages from the welcome to the library, one after the other. Over a library they come on a ground of their own.
final class TVConnectNavigationController: UINavigationController {

    private let backdrop = TVBackdropView()

    override init(rootViewController: UIViewController) {
        super.init(rootViewController: rootViewController)
        setNavigationBarHidden(true, animated: false)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .crossDissolve
    }

    override init(nibName: String?, bundle: Bundle?) {
        super.init(nibName: nibName, bundle: bundle)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        view.backgroundColor = .clear
        guard presentingViewController != nil, backdrop.superview == nil else { return }
        view.insertSubview(backdrop, at: 0)
        backdrop.pin(to: view)
    }
}

/// A page with its words on the left and what the person does on the right.
class TVConnectPage: UIViewController {

    let symbol = UIImageView()
    let heading = UILabel.tv(font: TVFont.hero, lines: 3)
    let body = UILabel.tv(font: TVFont.body, color: TVColor.secondInk, lines: 0)
    let hint = UILabel.tv(font: TVFont.caption, color: TVColor.secondInk, lines: 0)
    let side = UIView()
    private(set) lazy var words = UIStackView.tv(.vertical, spacing: 24, alignment: .leading, [symbol, heading, body, hint])

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        symbol.tintColor = TVColor.accent
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 72, weight: .medium)
        heading.accessibilityTraits = .header
        words.setCustomSpacing(34, after: symbol)
        hint.isHidden = true
        view.add(words, side)
        NSLayoutConstraint.activate([
            words.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 130),
            words.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            words.widthAnchor.constraint(equalToConstant: 720),
            side.leadingAnchor.constraint(equalTo: words.trailingAnchor, constant: 90),
            side.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -130),
            side.topAnchor.constraint(equalTo: view.topAnchor, constant: 120),
            side.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -120),
        ])
    }

    func say(_ title: String, _ text: String?, symbol name: String? = nil) {
        heading.text = title
        body.text = text
        body.isHidden = text?.isEmpty ?? true
        symbol.image = name.flatMap { UIImage(systemName: $0) }
        symbol.isHidden = name == nil
    }

    /// A smaller line under the words, and below it a command to type on a computer, which never breaks over two lines.
    func say(hint text: String?, command: String? = nil) {
        let whole = [text, command].compactMap { $0 }.joined(separator: "\n")
        guard whole != hint.text || hint.isHidden != (text == nil) else { return }
        let line = NSMutableAttributedString(string: whole, attributes: [.font: TVFont.caption, .foregroundColor: TVColor.secondInk])
        if let command {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingMiddle
            style.paragraphSpacingBefore = 8
            line.addAttributes(
                [.font: TVFont.code, .foregroundColor: TVColor.ink, .paragraphStyle: style], range: (whole as NSString).range(of: command)
            )
        }
        UIView.transition(with: words, duration: TVMetrics.Duration.fade, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            self.hint.attributedText = line
            self.hint.isHidden = text == nil
        }
    }

    /// Puts `view` in the middle of the right side, as wide as it.
    func fill(_ content: UIView, height: CGFloat? = nil) {
        side.subviews.forEach { $0.removeFromSuperview() }
        side.add(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: side.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: side.trailingAnchor),
            content.centerYAnchor.constraint(equalTo: side.centerYAnchor),
            content.topAnchor.constraint(greaterThanOrEqualTo: side.topAnchor),
        ])
    }
}

/// A short list of choices as tall as it needs to be. A choice keeps its row while others come and go around it, so the focus
/// stays on what the person was about to press.
final class TVOptionList: UIStackView {

    struct Option {
        var id: String
        var content: TVOptionCell.Content
        var run: () -> Void
    }

    private var rows: [(id: String, row: TVOptionRow)] = []

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 20
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        rows.first { $0.row.canBecomeFocused }.map { [$0.row] } ?? []
    }

    func show(_ options: [Option]) {
        let kept = Dictionary(rows.map { ($0.id, $0.row) }, uniquingKeysWith: { first, _ in first })
        let wanted = Set(options.map(\.id))
        for (id, row) in rows where !wanted.contains(id) { row.removeFromSuperview() }
        rows = options.map { ($0.id, kept[$0.id] ?? TVOptionRow()) }
        for (index, option) in options.enumerated() {
            let row = rows[index].row
            row.show(option)
            if !arrangedSubviews.indices.contains(index) || arrangedSubviews[index] !== row { insertArrangedSubview(row, at: index) }
        }
    }
}

/// One choice of a short list, drawn as the lists of the library draw theirs.
final class TVOptionRow: UIButton {

    private let cell = TVOptionCell(frame: .zero)
    private var run: (() -> Void)?
    private var isBusy = false

    init() {
        super.init(frame: .zero)
        configuration = nil
        cell.isUserInteractionEnabled = false
        addSubview(cell)
        cell.pin(to: self)
        heightAnchor.constraint(equalToConstant: 128).isActive = true
        addAction(UIAction { [weak self] _ in self?.run?() }, for: .primaryActionTriggered)
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var canBecomeFocused: Bool { !isBusy }

    func show(_ option: TVOptionList.Option) {
        run = option.run
        isBusy = option.content.isBusy
        cell.show(option.content)
        accessibilityLabel = cell.accessibilityLabel
        accessibilityTraits = cell.accessibilityTraits
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        coordinator.addCoordinatedAnimations { self.cell.standIn(focused: self.isFocused) }
    }
}
