import FlaccyCore
import FlaccyEngine
import UIKit

/// Play On beside the player: the devices a press sends the music to, and the music that is on another one, to control it where
/// it is or to play it here.
final class TVDevicesPanelViewController: TVPlayerPanelViewController, UICollectionViewDelegate {

    private nonisolated enum Row: Hashable, Sendable {
        case place(String?)
        case letGo
        case control(String)
        case playHere(String)
    }

    private nonisolated enum Part: Hashable, Sendable {
        case send
        case start
        case elsewhere
    }

    private let service = PlayOnService.shared
    private lazy var collection = UICollectionView(frame: .zero, collectionViewLayout: TVLayout.page { _, _ in
        TVLayout.rows(height: 122, spacing: 18, header: true, inset: 24)
    })
    private var data: UICollectionViewDiffableDataSource<Part, Row>?
    private var observers: [NSObjectProtocol] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        heading.text = PlayOnCopy.title
        collection.backgroundColor = .clear
        collection.delegate = self
        collection.register(TVOptionCell.self, forCellWithReuseIdentifier: TVOptionCell.reuseID)
        collection.register(TVHeaderView.self, forSupplementaryViewOfKind: TVHeaderView.kind, withReuseIdentifier: TVHeaderView.reuseID)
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
        data?.supplementaryViewProvider = { [weak self] view, kind, index in
            let header = view.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: TVHeaderView.reuseID, for: index)
            if let part = self?.data?.sectionIdentifier(for: index.section) { (header as? TVHeaderView)?.show(Self.title(of: part)) }
            return header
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
        let board = service.board
        let known = Set(data?.snapshot().itemIdentifiers ?? [])
        var snapshot = NSDiffableDataSourceSnapshot<Part, Row>()
        if isReady {
            let places = board.places.map(Row.place) + (service.target != nil && board.lead == .send ? [.letGo] : [])
            let elsewhere = board.elsewhere.flatMap { [Row.control($0), .playHere($0)] }
            let parts: [(Part, [Row])] = board.lead == .send ? [(.send, places), (.elsewhere, elsewhere)] : [(.elsewhere, elsewhere), (.start, places)]
            for (part, rows) in parts where !rows.isEmpty {
                snapshot.appendSections([part])
                snapshot.appendItems(rows, toSection: part)
            }
        }
        let rows = snapshot.itemIdentifiers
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

    private static func title(of part: Part) -> String {
        switch part {
        case .send: PlayOnCopy.sendTitle
        case .start: PlayOnCopy.startTitle
        case .elsewhere: PlayOnCopy.elsewhereTitle
        }
    }

    private func content(of row: Row) -> TVOptionCell.Content? {
        switch row {
        case .place(let id):
            let device = service.otherDevices.first { $0.id == id }
            return .init(
                symbol: PlayOnCopy.symbol(for: id.map(service.kind(of:)) ?? .tv), title: id.map(service.name(of:)) ?? PlayOnCopy.thisDevice,
                detail: id == nil ? localStatus : device.map(service.summary(of:)),
                isBusy: service.move.map { $0.to == id ?? service.selfID } ?? false, leadsOn: false
            )
        case .letGo:
            return .init(symbol: "xmark", title: PlayOnCopy.stopControlling, leadsOn: false)
        case .control(let id):
            guard let device = service.otherDevices.first(where: { $0.id == id }) else { return nil }
            return .init(
                symbol: PlayOnCopy.controlSymbol, title: PlayOnCopy.control(service.name(of: id)), detail: service.summary(of: device),
                leadsOn: false
            )
        case .playHere(let id):
            return .init(
                symbol: PlayOnCopy.playHereSymbol, title: PlayOnCopy.playHere(from: service.name(of: id)),
                isBusy: service.move?.from == id, leadsOn: false
            )
        }
    }

    private var localStatus: String {
        let engine = AudioPlayer.local.engine
        guard let track = engine.currentTrack else { return String(localized: "Not playing") }
        let line = track.artist.isEmpty ? track.title : [track.title, track.artist].joinedByDots()
        return engine.isPlaying ? line : String(localized: "Paused: \(line)")
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        switch data?.itemIdentifier(for: indexPath) {
        case .place(let id): service.send(to: id)
        case .letGo: service.control(nil)
        case .control(let id): service.control(id)
        case .playHere(let id): service.bringHere(from: id)
        case nil: break
        }
        render()
    }
}
