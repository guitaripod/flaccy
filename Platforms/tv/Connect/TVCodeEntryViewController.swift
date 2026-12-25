import FlaccyCore
import UIKit

/// A server from before devices could ask: it takes the code it shows for a new device, typed here.
final class TVCodeEntryViewController: TVConnectPage, UITextFieldDelegate {

    private let name: String
    private let model = AddFlaccyServerViewModel()
    private let field = UITextField()
    private let trouble = UILabel.tv(font: TVFont.caption, color: TVColor.warning, lines: 0)
    /// Whether the keyboard closed with its Go key, which connects at once.
    private var isGoing = false
    private lazy var connect = TVButton(String(localized: "Connect"), symbol: "arrow.forward", style: .prominent) { [weak self] in self?.go() }

    init(address: ServerJoinAddress, name: String) {
        self.name = name
        model.address = address.url.absoluteString
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        say(
            String(localized: "Type the code from \(name)"),
            String(localized: "On a Mac, Add a Device in Settings › Servers shows one. On other computers, run flaccy-server enroll."), symbol: "key"
        )
        say(hint: String(localized: "Update Flaccy Server to 1.9 and there is no code to type: you allow this Apple TV on your phone."))
        field.placeholder = String(localized: "Code")
        field.font = TVFont.body
        field.autocorrectionType = .no
        field.autocapitalizationType = .allCharacters
        field.returnKeyType = .go
        field.delegate = self
        field.accessibilityLabel = String(localized: "Code")
        field.heightAnchor.constraint(equalToConstant: 88).isActive = true
        trouble.isHidden = true
        let buttons = UIStackView.tv(.horizontal, spacing: 0, alignment: .center, [connect, UIView()])
        fill(UIStackView.tv(.vertical, spacing: 40, [field, trouble, buttons]))
        model.onChange = { [weak self] in self?.render() }
        NotificationCenter.default.addObserver(self, selector: #selector(typed), name: UITextField.textDidChangeNotification, object: field)
        render()
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { connect.isEnabled ? [connect] : [field] }

    @objc private func typed() {
        model.code = field.text ?? ""
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        isGoing = true
        textField.resignFirstResponder()
        return true
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        typed()
        field.text = model.code
        setNeedsFocusUpdate()
        if isGoing, model.canConnect { go() }
        isGoing = false
    }

    private func go() {
        Task { await model.connect() }
    }

    private func render() {
        connect.isEnabled = model.canConnect
        connect.isBusy = model.isChecking
        trouble.isHidden = true
        switch model.state {
        case .idle, .checking: break
        case .failed(let copy):
            trouble.text = "\(copy.title). \(copy.body)"
            trouble.isHidden = false
        case .connected(let connected):
            TVServerKeeper.shared.rememberConnection()
            guard let stack = navigationController else { return }
            stack.setViewControllers(stack.viewControllers.dropLast() + [TVArrivalViewController(server: connected.serverName)], animated: true)
        }
    }
}
