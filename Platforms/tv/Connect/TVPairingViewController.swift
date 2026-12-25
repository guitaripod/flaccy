import FlaccyCore
import MidgarCore
import UIKit

/// Asking to join: the server is looked up, both screens show the same four digits, and a press of Allow on a phone or a computer
/// lets this Apple TV in. Whatever goes wrong is said here, with the button that helps.
final class TVPairingViewController: TVConnectPage {

    private let addresses: [ServerJoinAddress]
    private var name: String
    private let code = TVCodeView()
    private let status = TVStatusView()
    private var joining: Task<Void, Never>?
    private var ticket: ServerJoinTicket?

    init(addresses: [ServerJoinAddress], name: String) {
        self.addresses = addresses
        self.name = name
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        side.addSubview(status)
        status.pin(to: side)
        start()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if navigationController == nil || isMovingFromParent { joining?.cancel() }
    }

    isolated deinit {
        joining?.cancel()
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { [status] }

    private func start() {
        joining?.cancel()
        ticket = nil
        say(name, String(localized: "This takes a few seconds."), symbol: "server.rack")
        say(hint: nil)
        show(status: String(localized: "Contacting \(name)…"), nil, symbol: nil)
        let flow = ServerJoinFlow(gateway: FlaccyServerJoinGateway())
        let ask = ServerJoinAsk(name: TVDeviceName.current, platform: "tvos")
        joining = Task { [weak self, addresses, name] in
            let outcome = await flow.join(candidates: addresses, knownName: name, as: ask) { moment in
                Task { @MainActor in self?.take(moment) }
            }
            guard !Task.isCancelled else { return }
            await self?.finish(outcome)
        }
    }

    private func take(_ moment: ServerJoinFlow.Moment) {
        switch moment {
        case .named(let known):
            name = known
            heading.text = known
        case .waiting(let ticket, let server):
            name = server
            self.ticket = ticket
            showCode(ticket.code)
        }
    }

    private func showCode(_ digits: String) {
        say(
            String(localized: "Allow this Apple TV"),
            String(localized: "\(name) is asking on your iPhone, iPad, Mac or Linux computer, wherever Flaccy is open. Check that it shows this number, then choose Allow."),
            symbol: "checkmark.shield"
        )
        say(hint: String(localized: "No other device yet? Run this on \(name):"), command: "flaccy-server device allow \(digits)")
        status.isHidden = true
        fillCode(digits)
        UIAccessibility.post(notification: .announcement, argument: String(localized: "The number is \(digits.map(String.init).joined(separator: " "))"))
    }

    private func fillCode(_ digits: String) {
        code.show(digits, caption: String(localized: "Waiting for you to allow it…"))
        guard code.superview == nil else { return }
        side.add(code)
        NSLayoutConstraint.activate([
            code.centerXAnchor.constraint(equalTo: side.centerXAnchor), code.centerYAnchor.constraint(equalTo: side.centerYAnchor),
        ])
        code.arrive()
    }

    private func finish(_ outcome: ServerJoinFlow.Outcome) async {
        switch outcome {
        case .admitted(let admission, let reach):
            await arrive(admission, reach: reach)
        case .needsCode(let server, let address):
            replace(with: TVCodeEntryViewController(address: address, name: server))
        case .denied(let server):
            show(
                status: String(localized: "\(server) said no"),
                String(localized: "Somebody chose Don’t Allow. Ask again whenever you are ready."), symbol: "hand.raised", [again, back]
            )
        case .expired:
            show(
                status: String(localized: "Nobody answered in time"),
                String(localized: "Open Flaccy on your iPhone, iPad, Mac or Linux computer, then ask again."), symbol: "clock.badge.exclamationmark", [again, back]
            )
        case .failed(let failure):
            let copy = FailureCopy(failure)
            show(status: copy.title, copy.body, symbol: "wifi.exclamationmark", [retry, back])
        case .cancelled: break
        }
    }

    private func arrive(_ admission: ServerAdmission, reach: ServerReach?) async {
        code.isAllowed = true
        do {
            _ = try await TVServerKeeper.shared.join(admission, reach: reach, others: addresses)
            replace(with: TVArrivalViewController(server: admission.serverName))
        } catch {
            MidgarLog.error("Joining after being allowed failed: \(error.localizedDescription)", category: .sync)
            let copy = FailureCopy(ServerSetupFailure(error: error, server: admission.serverName))
            show(status: copy.title, copy.body, symbol: "exclamationmark.triangle", [retry, back])
        }
    }

    private func replace(with page: UIViewController) {
        guard let stack = navigationController else { return }
        stack.setViewControllers(stack.viewControllers.dropLast() + [page], animated: true)
    }

    private var again: TVStatusView.Action {
        .init(title: String(localized: "Ask Again"), symbol: "arrow.clockwise") { [weak self] in self?.start() }
    }

    private var retry: TVStatusView.Action {
        .init(title: String(localized: "Try Again"), symbol: "arrow.clockwise") { [weak self] in self?.start() }
    }

    private var back: TVStatusView.Action {
        .init(title: String(localized: "Another Server"), symbol: "server.rack") { [weak self] in
            self?.navigationController?.popViewController(animated: true)
        }
    }

    private func show(status title: String, _ text: String?, symbol: String?, _ actions: [TVStatusView.Action] = []) {
        code.removeFromSuperview()
        status.isHidden = false
        status.show(symbol: symbol, title: title, body: text, actions: actions)
        if !actions.isEmpty {
            say(name, nil, symbol: "server.rack")
            say(hint: nil)
            setNeedsFocusUpdate()
        }
    }
}

/// The four digits, big enough to compare with a phone from across the room.
final class TVCodeView: UIView {

    private let digits = UIStackView.tv(.horizontal, spacing: 24, alignment: .center, [])
    private let caption = UILabel.tv(font: TVFont.caption, color: TVColor.secondInk, alignment: .center)
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        digits.semanticContentAttribute = .forceLeftToRight
        let line = UIStackView.tv(.horizontal, spacing: 18, alignment: .center, [spinner, caption])
        let column = UIStackView.tv(.vertical, spacing: 48, alignment: .center, [digits, line])
        addSubview(column)
        column.pin(to: self)
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var isAllowed = false {
        didSet {
            guard isAllowed != oldValue else { return }
            for case let tile as UILabel in digits.arrangedSubviews { tile.textColor = isAllowed ? TVColor.accent : TVColor.ink }
            caption.text = isAllowed ? String(localized: "Allowed") : caption.text
        }
    }

    func show(_ text: String, caption words: String) {
        isAllowed = false
        caption.text = words
        spinner.startAnimating()
        accessibilityLabel = "\(text.map(String.init).joined(separator: " ")). \(words)"
        digits.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for digit in text {
            let tile = UILabel.tv(String(digit), font: .monospacedDigitSystemFont(ofSize: 132, weight: .bold), alignment: .center)
            tile.adjustsFontForContentSizeCategory = false
            tile.backgroundColor = TVColor.platter
            tile.layer.cornerRadius = 28
            tile.layer.cornerCurve = .continuous
            tile.clipsToBounds = true
            NSLayoutConstraint.activate([tile.widthAnchor.constraint(equalToConstant: 150), tile.heightAnchor.constraint(equalToConstant: 200)])
            digits.addArrangedSubview(tile)
        }
    }

    /// The digits come up one after the other.
    func arrive() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        for (index, tile) in digits.arrangedSubviews.enumerated() {
            tile.alpha = 0
            tile.transform = CGAffineTransform(translationX: 0, y: 40).scaledBy(x: 0.9, y: 0.9)
            UIView.animate(withDuration: 0.6, delay: 0.08 * Double(index), usingSpringWithDamping: 0.75, initialSpringVelocity: 0) {
                tile.alpha = 1
                tile.transform = .identity
            }
        }
    }
}
