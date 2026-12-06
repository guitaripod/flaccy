import AppKit
import FlaccyEngine
import FlaccyServerEmbed
import MidgarCore

/// "Share this Mac's library" in Settings > Servers: the switch, the numbered path from a switch to music on an
/// iPhone, the status line, and while sharing the buttons to add a device or to get Tailscale. It follows the
/// sharing controller, the sync status and the purchase state while it is on screen.
final class ShareLibrarySection {

    let view = NSStackView()

    private weak var host: NSViewController?
    private let sharing: LibrarySharing
    private let toggle = NSSwitch()
    private let toggleLabel = NSTextField(labelWithString: SharingCopy.title)
    private lazy var localNetwork = NSButton(checkboxWithTitle: SharingCopy.localNetwork, target: self, action: #selector(localNetworkToggled))
    private let rail = MacSetupRail()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let syncLine = NSTextField(wrappingLabelWithString: "")
    private let firewall = NSTextField(wrappingLabelWithString: SharingCopy.firewallHint)
    private let buttons = NSStackView()
    private lazy var tailscale = PanelButton(title: SharingCopy.getTailscale) { [weak self] in self?.tailscaleTapped() }
    private lazy var guide = PanelButton(title: SharingCopy.fullGuide) { [weak self] in self?.guideTapped() }
    private lazy var proSync = PanelButton(title: String(localized: "Sync playlists, loves and history \u{00B7} Pro")) { [weak self] in
        self?.proTapped()
    }
    private var observers: [NSObjectProtocol] = []
    private var refresher: Timer?
    private var lastAnnounced = ""

    init(host: NSViewController, sharing: LibrarySharing = MacLibrarySharing.shared) {
        self.host = host
        self.sharing = sharing
        build()
    }

    func start() {
        let center = NotificationCenter.default
        let names = [
            LibrarySharing.didChange, FlaccyServerStatusStore.didChange, PurchaseManager.stateDidChange,
            PurchaseManager.entitlementsDidLoad,
        ]
        observers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.render() }
            }
        }
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.render() }
        }
        RunLoop.main.add(timer, forMode: .common)
        refresher = timer
        sharing.refresh()
        render()
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        refresher?.invalidate()
        refresher = nil
    }

    private func build() {
        view.orientation = .vertical
        view.alignment = .leading
        view.spacing = 10
        toggleLabel.font = .systemFont(ofSize: 13)
        toggle.target = self
        toggle.action = #selector(toggled)
        toggle.setAccessibilityLabel(SharingCopy.title)
        toggle.setAccessibilityIdentifier("settings.shareLibrary")
        let header = NSStackView(views: [toggleLabel, NSView(), toggle])
        header.orientation = .horizontal
        header.alignment = .centerY
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.setAccessibilityIdentifier("settings.shareLibrary.status")
        syncLine.font = .systemFont(ofSize: 12)
        syncLine.textColor = .secondaryLabelColor
        syncLine.setAccessibilityIdentifier("settings.shareLibrary.sync")
        firewall.font = .systemFont(ofSize: 12)
        firewall.textColor = .secondaryLabelColor
        firewall.setAccessibilityIdentifier("settings.shareLibrary.firewall")
        rail.setAccessibilityIdentifier("settings.shareLibrary.steps")
        tailscale.bezelStyle = .rounded
        tailscale.setAccessibilityIdentifier("settings.shareLibrary.tailscale")
        guide.image = MacSymbolImage.image("book")
        guide.imagePosition = .imageLeading
        guide.isBordered = false
        guide.contentTintColor = .flaccyAccent
        guide.setAccessibilityHelp(String(localized: "Opens the setup guide for every platform"))
        guide.setAccessibilityIdentifier("settings.shareLibrary.guide")
        proSync.isBordered = false
        proSync.contentTintColor = .flaccyAccent
        proSync.setAccessibilityHelp(String(localized: "Opens Flaccy Pro"))
        proSync.setAccessibilityIdentifier("settings.shareLibrary.pro")
        buttons.orientation = .horizontal
        buttons.spacing = 8
        localNetwork.setAccessibilityIdentifier("settings.shareLibrary.localNetwork")
        for item in [header, localNetwork, rail, status, syncLine, proSync, buttons, firewall, guide] {
            view.addArrangedSubview(item)
        }
        for item in [header, rail, status, syncLine, buttons, firewall] {
            item.widthAnchor.constraint(equalTo: view.widthAnchor).isActive = true
        }
    }

    #if DEBUG
    func clickSwitchForCapture() {
        toggle.performClick(nil)
    }
    #endif

    private func render() {
        let state = sharing.state
        toggle.state = sharing.isEnabled ? .on : .off
        localNetwork.state = sharing.sharesOnLocalNetwork ? .on : .off
        localNetwork.isHidden = !sharing.isEnabled
        rail.show(steps(for: state))
        let line = SharingCopy.statusLine(for: state)
        status.stringValue = line ?? ""
        status.isHidden = line == nil
        status.textColor = isFailure(state) ? .systemRed : .secondaryLabelColor
        if let line { announceIfChanged(line) }
        renderButtons(state)
        renderSync(state)
        firewall.isHidden = !sharing.firewallHintIsDue()
    }

    /// The three steps a person walks once, and the state each one is in now: sharing on is the first done, a
    /// device that has joined is the rest done, and the step to do next carries the accent and its button.
    private func steps(for state: LibrarySharing.State) -> [MacSetupRail.Step] {
        let sharing: LibrarySharing.Sharing?
        if case .sharing(let value) = state { sharing = value } else { sharing = nil }
        let joined = (sharing?.deviceCount ?? 0) > 0
        let first: MacSetupRail.State = sharing == nil ? .active : .done
        let second: MacSetupRail.State = joined ? .done : (sharing == nil ? .waiting : .active)
        let addDevice = sharing.map { current in
            MacSetupRail.Action(
                title: SharingCopy.addDevice, symbol: "qrcode",
                identifier: "settings.shareLibrary.addDevice",
                isEnabled: current.reachesOtherDevices
            ) { [weak self] in self?.addDeviceTapped() }
        }
        return [
            MacSetupRail.Step(title: SharingCopy.stepStartTitle, detail: SharingCopy.stepStartDetail, state: first),
            MacSetupRail.Step(title: SharingCopy.stepCodeTitle, detail: SharingCopy.stepCodeDetail, state: second, action: addDevice),
            MacSetupRail.Step(
                title: SharingCopy.stepScanTitle, detail: SharingCopy.stepScanDetail, state: joined ? .done : .waiting
            ),
        ]
    }

    private func isFailure(_ state: LibrarySharing.State) -> Bool {
        if case .failed = state { return true }
        return false
    }

    private func renderButtons(_ state: LibrarySharing.State) {
        buttons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard case .sharing(let sharing) = state else {
            buttons.isHidden = true
            return
        }
        if !sharing.reachesTailnet {
            tailscale.title = Tailscale.isInstalled ? SharingCopy.openTailscale : SharingCopy.getTailscale
            buttons.addArrangedSubview(tailscale)
        }
        buttons.isHidden = buttons.arrangedSubviews.isEmpty
    }

    private func renderSync(_ state: LibrarySharing.State) {
        let isOwn = ServerSyncService.engine.connectedServer.map { FlaccyServerLibrary.isThisDevicesOwn($0.url) } ?? false
        guard case .sharing = state, isOwn else {
            syncLine.isHidden = true
            proSync.isHidden = true
            return
        }
        let isPro = PurchaseManager.shared.includesServerSync
        proSync.isHidden = isPro
        syncLine.isHidden = !isPro
        syncLine.stringValue = String(localized: "This Mac's playlists, loves and history: \(FlaccyServerStatusStore.shared.status.statusLine)")
    }

    private func announceIfChanged(_ line: String) {
        guard line != lastAnnounced else { return }
        lastAnnounced = line
        NSAccessibility.post(
            element: status, notification: .announcementRequested,
            userInfo: [.announcement: line, .priority: NSAccessibilityPriorityLevel.medium.rawValue]
        )
    }

    @objc private func localNetworkToggled() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        sharing.setSharesOnLocalNetwork(localNetwork.state == .on)
    }

    @objc private func toggled() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        guard toggle.state == .on else {
            sharing.setEnabled(false)
            return
        }
        guard !sharing.hasBeenIntroduced else {
            sharing.setEnabled(true)
            return
        }
        introduce()
    }

    private func introduce() {
        let alert = NSAlert()
        alert.messageText = SharingCopy.introTitle
        alert.informativeText = SharingCopy.explanation
        alert.addButton(withTitle: SharingCopy.share)
        alert.addButton(withTitle: SharingCopy.notNow)
        guard let window = host?.view.window else {
            sharing.hasBeenIntroduced = true
            sharing.setEnabled(true)
            return
        }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            guard response == .alertFirstButtonReturn else {
                self.toggle.state = .off
                return
            }
            self.sharing.hasBeenIntroduced = true
            self.sharing.setEnabled(true)
        }
    }

    private func addDeviceTapped() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        host?.presentAsSheet(AddDevicePanelViewController(sharing: sharing))
    }

    private func tailscaleTapped() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        if Tailscale.isInstalled { Tailscale.open() } else { Tailscale.openDownloadPage() }
    }

    private func guideTapped() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        guard let url = SharingCopy.guideURL else { return }
        NSWorkspace.shared.open(url)
    }

    private func proTapped() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        (NSApp.delegate as? MacAppDelegate)?.presentPaywall()
    }
}
