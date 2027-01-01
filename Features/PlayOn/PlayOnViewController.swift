import FlaccyCore
import FlaccyEngine
import UIKit

/// The Play On sheet on iPhone and iPad. The music in hand stands at the top, and under it the places it can go: a tap sends it
/// there, and so does its cover thrown at one. Music that is on another device has a card of its own, to control it where it is
/// or to play it here. When Play On cannot work yet, the sheet says what it needs.
final class PlayOnViewController: UIViewController {

    static func present(from presenter: UIViewController, source: UIView?) {
        let controller = PlayOnViewController()
        if let source, presenter.traitCollection.horizontalSizeClass == .regular {
            controller.modalPresentationStyle = .popover
            controller.preferredContentSize = CGSize(width: popoverWidth, height: 560)
            controller.popoverPresentationController?.sourceView = source
            controller.popoverPresentationController?.sourceRect = source.bounds
            controller.popoverPresentationController.map { shapeSheet($0.adaptiveSheetPresentationController) }
        } else {
            controller.modalPresentationStyle = .pageSheet
            controller.sheetPresentationController.map(shapeSheet)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        presenter.present(controller, animated: true)
    }

    private static let popoverWidth: CGFloat = 400

    private static func shapeSheet(_ sheet: UISheetPresentationController) {
        sheet.opensAtHalf()
        sheet.prefersGrabberVisible = true
        sheet.preferredCornerRadius = 38
        sheet.prefersScrollingExpandsWhenScrolledToEdge = false
    }

    /// A place the music can go, as the tiles are told apart.
    private enum Spot: Hashable {
        case this
        case other(String)
        case airPlay

        init(device: String?) {
            self = device.map(Spot.other) ?? .this
        }

        var device: String? {
            if case .other(let id) = self { id } else { nil }
        }
    }

    private var service: PlayOnService { .shared }
    private let scroll = DeviceListScrollView()
    private let stack = UIStackView()
    private let hand = PlayOnHandView()
    private let placesHeading = PlayOnHeading()
    private let placesGrid = UIStackView()
    private let airPlay = PlayOnAirPlayTile()
    private let letGo = WholeWordButton(type: .system)
    private var tiles: [Spot: PlayOnPlaceTile] = [:]
    private var laidOut: [Spot] = []
    private let elsewhereHeading = PlayOnHeading()
    private let elsewhereStack = UIStackView()
    private var cards: [String: PlayOnElsewhereCard] = [:]
    private let message = PlayOnMessageView()
    private lazy var toss = PlayOnCoverThrow(cover: hand.cover, stage: view)
    private var observers: [NSObjectProtocol] = []
    /// The place the music is on its way to, from the tap or the throw until it is there. The tiles stand still meanwhile.
    private var sending: Spot?
    private var closesWhenSettled = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .flaccyGroupedBackground
        view.accessibilityIdentifier = "playOn.sheet"
        build()
        observe()
        render()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        fitPopoverToContent()
    }

    /// A popover as tall as what is in it, up to the room the screen gives; a sheet keeps its detents.
    private func fitPopoverToContent() {
        guard modalPresentationStyle == .popover, presentingViewController?.traitCollection.horizontalSizeClass == .regular else { return }
        let width = Self.popoverWidth
        let fitting = stack.systemLayoutSizeFitting(
            CGSize(width: width - 40, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        )
        let height = min(fitting.height + 56, 760).rounded(.up)
        guard abs(preferredContentSize.height - height) > 1 else { return }
        preferredContentSize = CGSize(width: width, height: height)
    }

    private func build() {
        buildLetGo()
        tiles[.airPlay] = airPlay
        placesGrid.axis = .vertical
        placesGrid.spacing = 10
        placesGrid.distribution = .fillEqually
        elsewhereHeading.show(PlayOnCopy.elsewhereTitle, PlayOnCopy.elsewhereHint)
        elsewhereStack.axis = .vertical
        elsewhereStack.spacing = 10
        message.onAction = { [weak self] in self?.messageActionTapped() }
        toss.places = { [weak self] in self?.openPlaces() ?? [] }
        toss.onLand = { [weak self] in self?.coverLanded(on: $0) }

        stack.axis = .vertical
        stack.spacing = 24
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [hand, placesHeading, placesGrid, letGo, elsewhereHeading, elsewhereStack, message] { stack.addArrangedSubview(view) }
        for heading in [placesHeading, elsewhereHeading] { stack.setCustomSpacing(12, after: heading) }

        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 28),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -28),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (sheet: PlayOnViewController, _) in
            sheet.layOutTiles(sheet.laidOut)
        }
    }

    /// The way to come back to this device and leave the music playing where it is.
    private func buildLetGo() {
        var configuration = UIButton.Configuration.gray()
        configuration.cornerStyle = .capsule
        configuration.title = PlayOnCopy.stopControlling
        configuration.image = UIImage(systemName: "xmark")
        configuration.imagePadding = 8
        configuration.preferredSymbolConfigurationForImage = .init(pointSize: 12, weight: .bold)
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 16)
        letGo.titleFont = { .scaled(.subheadline, size: 15, weight: .semibold) }
        letGo.configuration = configuration
        letGo.accessibilityIdentifier = "playOn.letGo"
        letGo.addAction(UIAction { [weak self] _ in self?.take(nil) }, for: .touchUpInside)
    }

    private func observe() {
        let center = NotificationCenter.default
        for name in [
            PlayOnService.didChange, PlaybackEngine.trackDidChange, PlaybackEngine.playbackStateDidChange,
            PurchaseManager.stateDidChange, FlaccyServerStatusStore.didChange,
        ] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.render() }
            })
        }
    }

    private enum Situation: Equatable {
        case noServer
        case needsPro
        case connecting(String)
        case alone(String)
        case devices
    }

    private var situation: Situation {
        guard let server = service.serverName else { return .noServer }
        guard PurchaseManager.shared.includesServerSync else { return .needsPro }
        guard service.isAvailable else { return .connecting(server) }
        return service.otherDevices.isEmpty ? .alone(server) : .devices
    }

    private func render() {
        if let sending, service.move == nil {
            if service.moveLanded { return arrive(at: sending) }
            self.sending = nil
        }
        if sending != nil { return renderTiles() }
        let situation = situation
        let board = situation == .devices ? service.board : PlayOn.Board(devices: [], own: service.localState, target: nil)
        renderHand(board)
        renderPlaces(board)
        renderElsewhere(board)
        renderMessage(situation)
        if closesWhenSettled, service.move == nil {
            closesWhenSettled = false
            closeSoon()
        }
    }

    /// The music is where it was sent: its tile says so, and the sheet has done its work.
    private func arrive(at spot: Spot) {
        renderTiles(landed: spot)
        guard !isBeingDismissed else { return }
        closeSoon()
    }

    private func closeSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.presentingViewController != nil, !self.isBeingDismissed else { return }
            self.dismiss(animated: true)
        }
    }

    private func renderHand(_ board: PlayOn.Board) {
        let target = service.target
        let engine = AudioPlayer.local.engine
        let track = target == nil ? engine.currentTrack : service.remoteCurrentTrack
        let isPlaying = target == nil ? engine.isPlaying : service.remotePlaying
        let device = target.map(service.name(of:)) ?? PlayOnCopy.thisDevice
        let place = track == nil ? String(localized: "Not playing")
                : PlayOnCopy.place(of: target.map(service.name(of:)), isPlaying: isPlaying)
        hand.apply(PlayOnHandView.Model(
            title: track?.title ?? device, artist: track?.artist ?? "", album: track?.albumTitle ?? "", hasMusic: track != nil,
            place: place, symbol: PlayOnCopy.symbol(for: target.map(service.kind(of:)) ?? PlayOnService.ownKind),
            isPlaying: isPlaying, showsVolume: target != nil && service.remoteVolume != nil
        ))
        letGo.isHidden = target == nil || board.lead == .start
        stack.setCustomSpacing(letGo.isHidden ? UIStackView.spacingUseDefault : 10, after: placesGrid)
    }

    private func renderPlaces(_ board: PlayOn.Board) {
        var spots = board.places.map(Spot.init(device:))
        let hasDevices = !spots.isEmpty
        if service.target == nil { spots.append(.airPlay) }
        placesHeading.isHidden = !hasDevices
        placesHeading.show(
            board.lead == .send ? PlayOnCopy.sendTitle : PlayOnCopy.startTitle,
            board.lead == .send ? PlayOnCopy.throwHint : PlayOnCopy.startHint
        )
        placesGrid.isHidden = spots.isEmpty
        if spots != laidOut { layOutTiles(spots) }
        renderTiles()
        standFirst(board.lead == .start && !board.elsewhere.isEmpty ? elsewhereHeading : placesHeading)
    }

    /// Music that plays elsewhere comes before the places when there is none in hand, since it is then what there is to take up.
    private func standFirst(_ heading: PlayOnHeading) {
        guard stack.arrangedSubviews.firstIndex(of: heading) != 1 else { return }
        let placesFirst = heading === placesHeading
        let order: [UIView] = placesFirst
            ? [placesHeading, placesGrid, letGo, elsewhereHeading, elsewhereStack]
            : [elsewhereHeading, elsewhereStack, placesHeading, placesGrid, letGo]
        for (index, view) in order.enumerated() { stack.insertArrangedSubview(view, at: index + 1) }
    }

    private func renderTiles(landed: Spot? = nil) {
        for spot in laidOut where spot != .airPlay {
            tiles[spot]?.apply(model(of: spot, arrival: spot == landed ? .landed : spot == sending ? .coming : .none))
        }
    }

    private func model(of spot: Spot, arrival: PlayOnPlaceTile.Model.Arrival) -> PlayOnPlaceTile.Model {
        let id = spot.device
        let name = id.map(service.name(of:)) ?? PlayOnCopy.thisDevice
        let device = service.otherDevices.first { $0.id == id }
        let state = id == nil ? service.localState : device?.state ?? .idle
        let song = id == nil ? AudioPlayer.local.engine.currentTrack?.title : device?.song?.title
        return PlayOnPlaceTile.Model(
            name: name, detail: state.hasMusic ? song ?? "" : String(localized: "Not playing"),
            symbol: PlayOnCopy.symbol(for: id.map(service.kind(of:)) ?? PlayOnService.ownKind),
            isPlaying: state == .playing && arrival == .none, arrival: arrival, spoken: PlayOnCopy.send(to: name)
        )
    }

    /// Up to three tiles on a line, each line as full as the others; one tile alone, and every tile at the accessibility text
    /// sizes, takes a line of its own.
    private func layOutTiles(_ spots: [Spot]) {
        laidOut = spots
        for spot in tiles.keys where spot != .airPlay && !spots.contains(spot) { tiles[spot] = nil }
        placesGrid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let isWide = spots.count == 1 || traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let columns = isWide ? 1 : spots.count == 2 || spots.count == 4 ? 2 : 3
        for start in stride(from: 0, to: spots.count, by: columns) {
            let line = UIStackView()
            line.spacing = 10
            line.distribution = .fillEqually
            for spot in spots[start..<min(start + columns, spots.count)] {
                let tile = tile(for: spot)
                tile.stand(wide: isWide)
                line.addArrangedSubview(tile)
            }
            while line.arrangedSubviews.count < columns { line.addArrangedSubview(UIView()) }
            placesGrid.addArrangedSubview(line)
        }
    }

    private func tile(for spot: Spot) -> PlayOnPlaceTile {
        if let tile = tiles[spot] { return tile }
        let tile = PlayOnPlaceTile()
        tile.accessibilityIdentifier = "playOn.device.\(spot.device ?? "this")"
        tile.addAction(UIAction { [weak self, weak tile] _ in
            guard let self, let tile, self.service.move == nil, self.sending == nil else { return }
            if self.service.board.lead == .send {
                self.toss.fly(to: tile)
            } else {
                self.take(spot.device)
            }
        }, for: .touchUpInside)
        tiles[spot] = tile
        return tile
    }

    private func renderElsewhere(_ board: PlayOn.Board) {
        elsewhereHeading.isHidden = board.elsewhere.isEmpty
        elsewhereStack.isHidden = board.elsewhere.isEmpty
        for (id, card) in cards where !board.elsewhere.contains(id) {
            card.removeFromSuperview()
            cards[id] = nil
        }
        for (index, id) in board.elsewhere.enumerated() {
            guard let device = service.otherDevices.first(where: { $0.id == id }) else { continue }
            let card = cards[id] ?? makeCard(for: id)
            if elsewhereStack.arrangedSubviews.firstIndex(of: card) != index {
                elsewhereStack.insertArrangedSubview(card, at: min(index, elsewhereStack.arrangedSubviews.count))
            }
            let track = device.song.map(service.shelf.track(for:))
            let name = service.name(of: id)
            card.apply(PlayOnElsewhereCard.Model(
                title: track?.title ?? name, artist: track?.artist ?? "", album: track?.albumTitle ?? "",
                place: PlayOnCopy.place(of: name, isPlaying: device.state == .playing),
                symbol: PlayOnCopy.symbol(for: service.kind(of: id)), isPlaying: device.state == .playing,
                isComing: service.move.map { $0.from == id } ?? false, canAct: service.move == nil
            ))
        }
    }

    private func makeCard(for device: String) -> PlayOnElsewhereCard {
        let card = PlayOnElsewhereCard(device: device)
        card.onControl = { [weak self] in self?.take(device) }
        card.onPlayHere = { [weak self] in self?.playHere(from: device) }
        cards[device] = card
        return card
    }

    private func renderMessage(_ situation: Situation) {
        switch situation {
        case .noServer:
            message.apply(title: PlayOnCopy.setupTitle, body: PlayOnCopy.setupBody, action: PlayOnCopy.setupAction, busy: false)
        case .needsPro:
            message.apply(title: PlayOnCopy.setupTitle, body: PlayOnCopy.proBody, action: PlayOnCopy.proAction, busy: false)
        case .connecting(let server):
            message.apply(title: PlayOnCopy.connecting(to: server), body: nil, action: nil, busy: true)
        case .alone(let server):
            message.apply(title: PlayOnCopy.emptyTitle, body: PlayOnCopy.emptyBody(server: server), action: nil, busy: false)
        case .devices:
            message.isHidden = true
            return
        }
        message.isHidden = false
    }

    private func messageActionTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        switch situation {
        case .noServer: AddFlaccyServerViewController.present(from: self)
        case .needsPro: PaywallViewController.presentSheet(from: self)
        default: break
        }
    }

    /// The tiles the cover can be thrown at: all of them while there is music in hand and none is on its way.
    private func openPlaces() -> [PlayOnPlaceTile] {
        guard service.board.lead == .send, service.move == nil, sending == nil else { return [] }
        return laidOut.compactMap { tiles[$0] }
    }

    private func coverLanded(on tile: PlayOnPlaceTile) {
        guard let spot = tiles.first(where: { $0.value === tile })?.key else { return }
        guard spot != .airPlay else { return airPlay.openPicker() }
        sending = spot
        service.send(to: spot.device)
        render()
    }

    /// Works `device` from here, nil to come back to this one, and leaves all music where it is.
    private func take(_ device: String?) {
        guard service.move == nil else { return }
        service.control(device)
        closesWhenSettled = true
        render()
    }

    private func playHere(from device: String) {
        service.bringHere(from: device)
        closesWhenSettled = true
        render()
    }
}

/// The heading of one half of the Play On sheet, with a line under it that says what can be done there.
private final class PlayOnHeading: UIStackView {

    private let titleLabel = WholeWordLabel()
    private let hintLabel = UILabel()

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 3
        titleLabel.font = .scaled(.title3, size: 20, weight: .bold)
        titleLabel.accessibilityTraits = .header
        hintLabel.font = .scaled(.footnote, size: 13, weight: .regular)
        hintLabel.textColor = .flaccySecondaryLabel
        for label in [titleLabel, hintLabel] {
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            addArrangedSubview(label)
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ title: String, _ hint: String) {
        titleLabel.text = title
        hintLabel.text = hint
    }
}

/// Hands a touch to the volume bar and to the cover the moment it lands, where a scroll view first waits to see whether the
/// finger scrolls. Anywhere else a drag still scrolls, even one that starts on a device.
private final class DeviceListScrollView: UIScrollView {

    override init(frame: CGRect) {
        super.init(frame: frame)
        delaysContentTouches = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func touchesShouldCancel(in view: UIView) -> Bool {
        !(view is VolumeBar || view is PlayOnCoverView)
    }
}
