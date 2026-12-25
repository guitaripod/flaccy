import FlaccyCore
import UIKit

/// Typing where the server is, for one that is not on this network. Tailscale's own app for Apple TV makes it reachable; the
/// page says so before anybody types.
final class TVAddressViewController: TVConnectPage, UITextFieldDelegate {

    private let field = UITextField()
    /// Whether the keyboard closed with its Go key, which connects at once.
    private var isGoing = false
    private lazy var connect = TVButton(String(localized: "Connect"), symbol: "arrow.forward", style: .prominent) { [weak self] in self?.go() }

    override func viewDidLoad() {
        super.viewDidLoad()
        say(
            String(localized: "Where is your server?"),
            String(localized: "Type its name or address on Tailscale, such as homeserver or 100.64.0.7. Tailscale on your computer’s menu shows both."),
            symbol: "network"
        )
        say(hint: String(localized: "Tailscale has to be on here as well: get it from the App Store on this Apple TV and sign in with the same account."))
        field.placeholder = String(localized: "homeserver or 100.64.0.7")
        field.font = TVFont.body
        field.textContentType = .URL
        field.keyboardType = .URL
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.returnKeyType = .go
        field.delegate = self
        field.accessibilityLabel = String(localized: "Server address")
        field.heightAnchor.constraint(equalToConstant: 88).isActive = true
        let buttons = UIStackView.tv(.horizontal, spacing: 0, alignment: .center, [connect, UIView()])
        fill(UIStackView.tv(.vertical, spacing: 44, [field, buttons]))
        refresh()
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: UITextField.textDidChangeNotification, object: field)
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { connect.isEnabled ? [connect] : [field] }

    @objc private func refresh() {
        connect.isEnabled = ServerAddressInput(field.text ?? "") != nil
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        isGoing = true
        textField.resignFirstResponder()
        return true
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        refresh()
        setNeedsFocusUpdate()
        if isGoing { go() }
        isGoing = false
    }

    private func go() {
        guard let input = ServerAddressInput(field.text ?? "") else { return }
        navigationController?.pushViewController(
            TVPairingViewController(addresses: [ServerJoinAddress(url: input.baseURL)], name: input.displayName), animated: true
        )
    }
}
