import AuthenticationServices
import FlaccyCore
import FlaccyEngine
import MidgarBoardUI
import MidgarCore
import MidgarUI
import UIKit

/// Settings on the TV: the server the music comes from, Flaccy Pro, how the music plays, and the ways to reach me. Each row says
/// what it does; the large words on the left repeat the one under the focus.
final class TVSettingsViewController: UIViewController, UICollectionViewDelegate {

    private nonisolated enum Section: Hashable, Sendable {
        case server, pro, playback, lastFM, about
    }

    private nonisolated enum Row: Hashable, Sendable {
        case server, reconnect, leave, connect
        case plan, restore
        case soundCheck, autoplay
        case lastFM, lastFMAccount, lastFMDisconnect
        case bug, usageCounts, privacy, terms, version
    }

    private let symbol = UIImageView()
    private let heading = UILabel.tv(font: TVFont.title, lines: 3, alignment: .center)
    private let body = UILabel.tv(font: TVFont.body, color: TVColor.secondInk, lines: 0, alignment: .center)
    private lazy var collection = UICollectionView(frame: .zero, collectionViewLayout: TVLayout.page { _, _ in
        let section = TVLayout.rows(height: 116, spacing: 14, header: true, inset: 40)
        section.contentInsets.bottom = 30
        return section
    })
    private var data: UICollectionViewDiffableDataSource<Section, Row>?
    private var observers: [NSObjectProtocol] = []
    private var isRestoring = false
    private var isLeaving = false
    private var isConnecting = false
    private var pending: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        build()
        makeData()
        for name in TVLibraryState.changes + [
            PurchaseManager.stateDidChange, PurchaseManager.entitlementsDidLoad, SoundCheckStore.didChange, RemoteAvailability.didChange,
            MidgarBugBoard.didChange, LastFMService.authDidChange,
        ] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.renderSoon() }
            })
        }
        render()
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        render()
        Task { await PurchaseManager.shared.loadOffersIfNeeded() }
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { [collection] }

    private func build() {
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 130, weight: .regular)
        symbol.tintColor = TVColor.accent
        symbol.contentMode = .center
        symbol.heightAnchor.constraint(equalToConstant: 200).isActive = true
        let words = UIStackView.tv(.vertical, spacing: 26, alignment: .fill, [symbol, heading, body])
        collection.backgroundColor = .clear
        collection.delegate = self
        collection.remembersLastFocusedIndexPath = true
        view.add(words, collection)
        NSLayoutConstraint.activate([
            words.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 120),
            words.widthAnchor.constraint(equalToConstant: 640),
            words.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: 40),
            collection.leadingAnchor.constraint(equalTo: words.trailingAnchor, constant: 80),
            collection.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -60),
            collection.topAnchor.constraint(equalTo: view.topAnchor),
            collection.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        setContentScrollView(collection, for: .top)
    }

    private func makeData() {
        collection.register(TVOptionCell.self, forCellWithReuseIdentifier: TVOptionCell.reuseID)
        collection.register(TVHeaderView.self, forSupplementaryViewOfKind: TVHeaderView.kind, withReuseIdentifier: TVHeaderView.reuseID)
        let data = UICollectionViewDiffableDataSource<Section, Row>(collectionView: collection) { [weak self] view, index, row in
            let cell = view.dequeueReusableCell(withReuseIdentifier: TVOptionCell.reuseID, for: index)
            if let self { (cell as? TVOptionCell)?.show(self.content(of: row)) }
            return cell
        }
        data.supplementaryViewProvider = { [weak self] view, kind, index in
            let header = view.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: TVHeaderView.reuseID, for: index)
            if let section = self?.data?.sectionIdentifier(for: index.section) { (header as? TVHeaderView)?.show(Self.title(of: section)) }
            return header
        }
        self.data = data
    }

    private static func title(of section: Section) -> String {
        switch section {
        case .server: String(localized: "Flaccy Server")
        case .pro: String(localized: "Flaccy Pro")
        case .playback: String(localized: "Playback")
        case .lastFM: "Last.fm"
        case .about: String(localized: "About")
        }
    }

    private func renderSoon() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.render()
        }
    }

    /// A server that let this Apple TV go has nothing to sync, only a way back in.
    private var serverRows: [Row] {
        let keeper = TVServerKeeper.shared
        guard keeper.hasServer else { return [.connect] }
        return [.server, keeper.removedFrom == nil ? .reconnect : .connect, .leave]
    }

    private func render() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Row>()
        snapshot.appendSections([.server, .pro, .playback, .lastFM, .about])
        snapshot.appendItems(serverRows, toSection: .server)
        snapshot.appendItems(PurchaseManager.shared.state.isPurchased ? [.plan] : [.plan, .restore], toSection: .pro)
        snapshot.appendItems([.soundCheck, .autoplay], toSection: .playback)
        snapshot.appendItems(LastFMService.shared.isAuthenticated ? [.lastFMAccount, .lastFMDisconnect] : [.lastFM], toSection: .lastFM)
        snapshot.appendItems([.bug, .usageCounts, .privacy, .terms, .version], toSection: .about)
        let known = Set(data?.snapshot().itemIdentifiers ?? [])
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { known.contains($0) })
        data?.apply(snapshot, animatingDifferences: false)
        if let focused = collection.indexPathsForVisibleItems.first(where: { collection.cellForItem(at: $0)?.isFocused == true }) {
            explain(focused)
        } else if heading.text == nil {
            explain(IndexPath(item: 0, section: 0))
        }
    }

    private func content(of row: Row) -> TVOptionCell.Content {
        let keeper = TVServerKeeper.shared
        switch row {
        case .server:
            return .init(symbol: "server.rack", title: keeper.serverName ?? "", detail: serverLine, leadsOn: false)
        case .reconnect:
            return .init(symbol: "arrow.clockwise", title: String(localized: "Sync Now"), leadsOn: false)
        case .leave:
            return .init(symbol: "rectangle.portrait.and.arrow.right", title: String(localized: "Disconnect"), isBusy: isLeaving, leadsOn: false)
        case .connect:
            return .init(symbol: "server.rack", title: TVServerCopy.connect)
        case .plan:
            return .init(symbol: "sparkles", title: planTitle, detail: planLine, leadsOn: PurchaseManager.shared.state.leavesAPlanToTake)
        case .restore:
            return .init(symbol: "arrow.uturn.backward", title: String(localized: "Restore Purchases"), isBusy: isRestoring, leadsOn: false)
        case .soundCheck:
            return .init(symbol: "waveform", title: SoundCheckCopy.title, value: Self.onOff(SoundCheckStore.shared.isOn), leadsOn: false)
        case .autoplay:
            return .init(
                symbol: "infinity", title: String(localized: "Autoplay Similar"),
                value: Self.onOff(AudioPlayer.shared.autoplaySimilarWhenQueueEnds), leadsOn: false
            )
        case .lastFM:
            return .init(symbol: "dot.radiowaves.left.and.right", title: String(localized: "Connect to Last.fm"), isBusy: isConnecting)
        case .lastFMAccount:
            return .init(symbol: "dot.radiowaves.left.and.right", title: String(localized: "Last.fm Account"), value: LastFMService.shared.username)
        case .lastFMDisconnect:
            return .init(symbol: "rectangle.portrait.and.arrow.right", title: String(localized: "Disconnect"), leadsOn: false)
        case .bug:
            return .init(symbol: MidgarBugBoard.symbolName, title: MidgarBugBoard.title, detail: MidgarBugBoard.detail)
        case .usageCounts:
            return .init(symbol: "chart.bar", title: MidgarUsageCounts.title, value: MidgarUsageCounts.status, leadsOn: false)
        case .privacy: return .init(symbol: "hand.raised", title: String(localized: "Privacy Policy"))
        case .terms: return .init(symbol: "doc.text", title: String(localized: "Terms of Use"))
        case .version: return .init(symbol: "info.circle", title: String(localized: "Version"), value: Self.version, leadsOn: false)
        }
    }

    private static func onOff(_ isOn: Bool) -> String { isOn ? String(localized: "On") : String(localized: "Off") }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }

    private var serverLine: String {
        if let trouble = TVLibraryState.words(), trouble.symbol != nil { return trouble.title }
        return FlaccyServerStatusStore.shared.status.statusLine
    }

    private var planTitle: String {
        switch PurchaseManager.shared.state {
        case .purchased(.lifetime): String(localized: "Lifetime")
        case .purchased(.yearly): String(localized: "Yearly")
        case .purchased(.monthly): PaywallCopy.monthlyTitle
        case .trialNotStarted, .trial, .expired, .secondLookReady: HomeCopy.seePlans
        }
    }

    private var planLine: String {
        let manager = PurchaseManager.shared
        return PaywallCopy.settingsSentence(state: manager.state, lifetime: manager.lifetimeOfferToPresent) ?? PaywallCopy.statusLine(for: manager.state)
    }

    /// The large words for a row: what it is for, in a sentence.
    private func words(for row: Row) -> (symbol: String, title: String, body: String) {
        let content = content(of: row)
        let name = TVServerKeeper.shared.serverName ?? String(localized: "Flaccy Server")
        let text = switch row {
        case .server: [serverLine, countLine].compactMap { $0 }.joined(separator: "\n")
        case .reconnect: String(localized: "Looks for \(name) again and reads what is new on it.")
        case .leave: TVServerCopy.leaving(name)
        case .connect: TVServerKeeper.shared.removedFrom == nil ? TVServerCopy.pitch : TVServerCopy.removedBody
        case .plan: PurchaseManager.shared.state.isPurchased ? PaywallCopy.statusLine(for: PurchaseManager.shared.state) : PaywallCopy.subhead
        case .restore: String(localized: "Bought Flaccy Pro on your iPhone, iPad or Mac? It is yours here too.")
        case .soundCheck: SoundCheckCopy.hint
        case .autoplay: String(localized: "Keeps a similar-music station going when the queue ends")
        case .lastFM: String(localized: "Signs in to Last.fm to scrobble your listens")
        case .lastFMAccount: LastFMService.shared.username.map { String(localized: "Connected as \($0)") } ?? String(localized: "Connected to Last.fm")
        case .lastFMDisconnect: String(localized: "Your listens will no longer be scrobbled. Your library, play history, and loved tracks stay on this device.")
        case .bug: MidgarBugBoard.invitation
        case .usageCounts: MidgarUsageCounts.promise
        case .privacy, .terms: String(localized: "Opens on your phone.")
        case .version: String(localized: "Flaccy for Apple TV")
        }
        return (content.symbol, content.title, text)
    }

    private var countLine: String? {
        let library = Library.shared
        guard !library.allTracks.isEmpty else { return nil }
        return [HomeCopy.songCount(library.allTracks.count), String(localized: "\(library.albums.count) albums")].joinedByDots()
    }

    private func explain(_ index: IndexPath) {
        guard let row = data?.itemIdentifier(for: index) else { return }
        let (name, title, text) = words(for: row)
        guard title != heading.text || text != body.text else { return }
        symbol.image = UIImage(systemName: name)
        heading.text = title
        body.text = text
    }

    func collectionView(
        _ collectionView: UICollectionView, didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
        with coordinator: UIFocusAnimationCoordinator
    ) {
        if let index = context.nextFocusedIndexPath { explain(index) }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let row = data?.itemIdentifier(for: indexPath) else { return }
        switch row {
        case .server where TVServerKeeper.shared.removedFrom != nil: TVRouter.shared.openConnect()
        case .server, .reconnect: TVServerKeeper.shared.lookAgain()
        case .leave: askToLeave()
        case .connect: TVRouter.shared.openConnect()
        case .plan:
            if PurchaseManager.shared.state.leavesAPlanToTake { TVRouter.shared.openPaywall() }
        case .restore: restore()
        case .soundCheck: SoundCheckStore.shared.setOn(!SoundCheckStore.shared.isOn)
        case .autoplay: AudioPlayer.shared.autoplaySimilarWhenQueueEnds.toggle()
        case .lastFM: connectLastFM()
        case .lastFMAccount: showLastFMProfile()
        case .lastFMDisconnect: askToDisconnectLastFM()
        case .bug: MidgarBugBoard.open(from: self)
        case .usageCounts: MidgarSignals.isEnabled.toggle()
        case .privacy: present(TVLinkViewController(title: String(localized: "Privacy Policy"), url: LegalLinks.privacyURL), animated: true)
        case .terms: present(TVLinkViewController(title: String(localized: "Terms of Use"), url: LegalLinks.termsURL), animated: true)
        case .version: break
        }
        render()
    }

    private func connectLastFM() {
        guard !isConnecting, let window = view.window else { return }
        isConnecting = true
        render()
        Task {
            defer {
                isConnecting = false
                render()
            }
            do {
                try await LastFMService.shared.authenticate(from: window)
                TVRouter.shared.toast(String(localized: "Connected to Last.fm"), style: .success)
            } catch {
                MidgarLog.error("Last.fm auth failed: \(error.localizedDescription)", category: .auth)
                guard !isAuthCancellation(error) else { return }
                TVRouter.shared.alert(
                    String(localized: "Couldn't Connect to Last.fm"),
                    (error as? LastFMError)?.errorDescription
                        ?? String(localized: "Last.fm sign-in didn't complete: \(error.localizedDescription)")
                )
            }
        }
    }

    private func isAuthCancellation(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == ASWebAuthenticationSessionError.errorDomain
            && nsError.code == ASWebAuthenticationSessionError.canceledLogin.rawValue
    }

    private func showLastFMProfile() {
        guard let username = LastFMService.shared.username,
              let url = URL(string: "https://www.last.fm/user/\(username)") else { return }
        present(TVLinkViewController(title: String(localized: "Last.fm Account"), url: url), animated: true)
    }

    private func askToDisconnectLastFM() {
        TVRouter.shared.alert(
            String(localized: "Disconnect Last.fm"),
            String(localized: "Your listens will no longer be scrobbled. Your library, play history, and loved tracks stay on this device."),
            actions: [
                UIAlertAction(title: String(localized: "Disconnect"), style: .destructive) { _ in LastFMService.shared.logout() },
                UIAlertAction(title: String(localized: "Cancel"), style: .cancel),
            ]
        )
    }

    private func askToLeave() {
        let name = TVServerKeeper.shared.serverName ?? String(localized: "Flaccy Server")
        TVRouter.shared.alert(String(localized: "Disconnect from \(name)?"), TVServerCopy.leaving(name), actions: [
            UIAlertAction(title: String(localized: "Disconnect"), style: .destructive) { [weak self] _ in self?.leave(name) },
            UIAlertAction(title: String(localized: "Cancel"), style: .cancel),
        ])
    }

    private func leave(_ name: String) {
        guard !isLeaving else { return }
        isLeaving = true
        render()
        Task {
            defer {
                isLeaving = false
                render()
            }
            do {
                try await TVServerKeeper.shared.disconnect()
                if Library.shared.albums.isEmpty { TVRouter.shared.leaveLibrary() }
                TVRouter.shared.toast(String(localized: "Disconnected from \(name)"), style: .success)
            } catch {
                MidgarLog.error("Leaving the server failed: \(error.localizedDescription)", category: .sync)
                TVRouter.shared.toast(String(localized: "Couldn’t disconnect. Try again in a moment."), style: .error)
            }
        }
    }

    private func restore() {
        guard !isRestoring else { return }
        isRestoring = true
        render()
        Task {
            let outcome = await PurchaseManager.shared.restore()
            isRestoring = false
            render()
            switch outcome {
            case .restored: TVRouter.shared.toast(PaywallCopy.statusLine(for: PurchaseManager.shared.state), style: .success)
            case .nothingToRestore:
                TVRouter.shared.alert(String(localized: "Nothing to Restore"), String(localized: "No previous purchase was found for this Apple Account."))
            case .cancelled: break
            case .failed:
                TVRouter.shared.alert(
                    String(localized: "Restore Failed"), String(localized: "Couldn't reach the App Store. Check your connection and try again.")
                )
            }
        }
    }
}
