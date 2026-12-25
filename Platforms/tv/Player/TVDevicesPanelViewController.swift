import FlaccyCore
import FlaccyEngine
import UIKit

/// Play On beside the player: this Apple TV and the person's other devices, and the music moves to the one that is pressed.
final class TVDevicesPanelViewController: TVPlayerPanelViewController, UICollectionViewDelegate {

    private nonisolated enum Row: Hashable, Sendable {
        case this
        case other(String)
    }

    private let service = PlayOnService.shared
    private lazy var collection = UICollectionView(frame: .zero, collectionViewLayout: TVLayout.page { _, _ in
        TVLayout.rows(height: 122, spacing: 18, inset: 24)
    })
    private var data: UICollectionViewDiffableDataSource<Int, Row>?
    private var observers: [NSObjectProtocol] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        heading.text = PlayOnCopy.title
        collection.backgroundColor = .clear
        collection.delegate = self
        collection.register(TVOptionCell.self, forCellWithReuseIdentifier: TVOptionCell.reuseID)
        view.add(top)
        view.insertSubview(collection, at: 0)
        collection.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: view.topAnchor),
            top.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 42),
            top.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -42),
            collection.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 34),
            collection.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collection.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collection.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        data = UICollectionViewDiffableDataSource(collectionView: collection) { [weak self] view, index, row in
            let cell = view.dequeueReusableCell(withReuseIdentifier: TVOptionCell.reuseID, for: index)
            if let content = self?.content(of: row) { (cell as? TVOptionCell)?.show(content) }
            return cell
        }
        for name in [
            PlayOnService.didChange, PlaybackEngine.trackDidChange, PlaybackEngine.playbackStateDidChange, PurchaseManager.stateDidChange,
            FlaccyServerStatusStore.didChange,
        ] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.render() }
            })
        }
        render()
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { status.isHidden ? [collection] : [status] }

    private func render() {
        let devices = service.otherDevices
        let wasReady = status.isHidden
        if let server = service.serverName {
            if !PurchaseManager.shared.includesServerSync {
                say(PlayOnCopy.setupTitle, PlayOnCopy.proBody, symbol: PlayOnCopy.buttonSymbol, .init(title: PlayOnCopy.proAction, symbol: "sparkles") {
                    TVRouter.shared.openPaywall()
                })
            } else if !service.isAvailable {
                say(PlayOnCopy.connecting(to: server), nil, symbol: nil)
            } else if devices.isEmpty {
                say(PlayOnCopy.emptyTitle, PlayOnCopy.emptyBody(server: server), symbol: PlayOnCopy.buttonSymbol)
            } else {
                status.isHidden = true
            }
        } else {
            say(PlayOnCopy.setupTitle, PlayOnCopy.setupBody, symbol: PlayOnCopy.buttonSymbol, .init(title: TVServerCopy.connect, symbol: "server.rack") {
                TVRouter.shared.openConnect()
            })
        }
        let isReady = status.isHidden
        top.isHidden = !isReady
        collection.isHidden = !isReady
        note.text = prompt
        let rows: [Row] = isReady ? [.this] + devices.map { .other($0.id) } : []
        let known = Set(data?.snapshot().itemIdentifiers ?? [])
        var snapshot = NSDiffableDataSourceSnapshot<Int, Row>()
        snapshot.appendSections([0])
        snapshot.appendItems(rows)
        snapshot.reconfigureItems(rows.filter { known.contains($0) })
        data?.apply(snapshot, animatingDifferences: view.window != nil && isReady && !known.isEmpty)
        if wasReady != isReady { setNeedsFocusUpdate() }
    }

    private func say(_ title: String, _ body: String?, symbol: String?, _ action: TVStatusView.Action? = nil) {
        status.isHidden = false
        status.show(symbol: symbol, title: title, body: body, actions: action.map { [$0] } ?? [])
    }

    private var prompt: String {
        if let move = service.move {
            return PlayOnCopy.moving(to: move.to == service.selfID ? PlayOnCopy.thisDevice : service.name(of: move.to))
        }
        return service.target.map { PlayOnCopy.playingOn(service.name(of: $0)) } ?? PlayOnCopy.prompt
    }

    private func content(of row: Row) -> TVOptionCell.Content? {
        switch row {
        case .this:
            let engine = AudioPlayer.local.engine
            let line = engine.currentTrack.map { $0.artist.isEmpty ? $0.title : [$0.title, $0.artist].joinedByDots() }
            let status = line.map { engine.isPlaying ? $0 : String(localized: "Paused: \($0)") } ?? String(localized: "Not playing")
            return .init(
                symbol: PlayOnCopy.symbol(for: .tv), title: PlayOnCopy.thisDevice, detail: status, isChosen: service.target == nil,
                isBusy: service.move.map { $0.to == service.selfID } ?? false, leadsOn: false
            )
        case .other(let id):
            guard let device = service.otherDevices.first(where: { $0.id == id }) else { return nil }
            return .init(
                symbol: PlayOnCopy.symbol(for: service.kind(of: id)), title: service.name(of: id), detail: service.summary(of: device),
                isChosen: service.target == id, isBusy: service.move?.to == id, leadsOn: false
            )
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        switch data?.itemIdentifier(for: indexPath) {
        case .this: service.choose(nil)
        case .other(let id): service.choose(id)
        case nil: break
        }
        render()
    }

    func collectionView(
        _ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let index = indexPaths.first, case .other(let id)? = data?.itemIdentifier(for: index) else { return nil }
        let service = service
        var actions: [UIMenuElement] = []
        if service.canPlayHere(from: id) {
            actions.append(UIAction(title: PlayOnCopy.playHere, image: UIImage(systemName: PlayOnCopy.playHereSymbol)) { _ in service.bringHere(from: id) })
        }
        if service.target != id {
            actions.append(UIAction(title: PlayOnCopy.controlAction, image: UIImage(systemName: PlayOnCopy.controlSymbol)) { _ in service.control(id) })
        }
        guard !actions.isEmpty else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in UIMenu(title: service.name(of: id), children: actions) })
    }
}
