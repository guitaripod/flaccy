import AppKit
import FlaccyCore
import FlaccyEngine

/// The Play On popover from the transport bar. The music in hand stands at the top, and under it the places a click sends it.
/// Music that is on another device stands on its own, to control it where it is or to play it here. When Play On cannot work
/// yet, the popover says what it needs.
final class MacPlayOnViewController: NSViewController {

    private static let width: CGFloat = 356
    private var service: PlayOnService { .shared }
    private let stack = NSStackView()
    private let hand = MacPlayOnSongView(coverSide: 64)
    private let letGo = NSButton(title: PlayOnCopy.stopControlling, target: nil, action: nil)
    private let placesHeading = MacPlayOnHeading()
    private let placesStack = NSStackView()
    private var placeRows: [String?: MacPlayOnPlaceRow] = [:]
    private let elsewhereHeading = MacPlayOnHeading()
    private let elsewhereStack = NSStackView()
    private var cards: [String: MacPlayOnElsewhereCard] = [:]
    private let volumeRow = NSStackView()
    private let volumeSlider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let message = MacPlayOnMessageView()
    private var observers: [NSObjectProtocol] = []
    /// The place the music is on its way to, from the click until it is there. The rows stand still meanwhile.
    private var sending: String??
    private var closesWhenSettled = false

    override func loadView() {
        letGo.bezelStyle = .push
        letGo.controlSize = .large
        letGo.target = self
        letGo.action = #selector(letGoPressed)
        letGo.setAccessibilityIdentifier("playOn.letGo")
        elsewhereHeading.show(PlayOnCopy.elsewhereTitle, PlayOnCopy.elsewhereHint)
        for (list, spacing) in [(placesStack, 2), (elsewhereStack, 8)] {
            list.orientation = .vertical
            list.alignment = .leading
            list.spacing = CGFloat(spacing)
        }
        buildVolumeRow()
        message.onAction = { [weak self] in self?.messageActionPressed() }

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        for view in [hand, volumeRow, placesHeading, placesStack, letGo, elsewhereHeading, elsewhereStack, message] {
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalToConstant: Self.width - 32).isActive = true
        }
        stack.setCustomSpacing(12, after: hand)
        for heading in [placesHeading, elsewhereHeading] { stack.setCustomSpacing(8, after: heading) }
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            content.widthAnchor.constraint(equalToConstant: Self.width),
        ])
        content.setAccessibilityIdentifier("playOn.popover")
        view = content
    }

    private func buildVolumeRow() {
        let quiet = NSImageView(image: NSImage(systemSymbolName: "speaker.fill", accessibilityDescription: nil) ?? NSImage())
        let loud = NSImageView(image: NSImage(systemSymbolName: "speaker.wave.3.fill", accessibilityDescription: nil) ?? NSImage())
        for icon in [quiet, loud] {
            icon.contentTintColor = .secondaryLabelColor
            icon.symbolConfiguration = .init(pointSize: 11, weight: .medium)
        }
        volumeSlider.controlSize = .small
        volumeSlider.target = self
        volumeSlider.action = #selector(volumeChanged)
        volumeSlider.setAccessibilityLabel(PlayOnCopy.volume)
        volumeSlider.setAccessibilityIdentifier("playOn.volume")
        volumeRow.orientation = .horizontal
        volumeRow.spacing = 8
        volumeRow.alignment = .centerY
        for view in [quiet, volumeSlider, loud] { volumeRow.addArrangedSubview(view) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let center = NotificationCenter.default
        for name in [
            PlayOnService.didChange, PlaybackEngine.trackDidChange, PlaybackEngine.playbackStateDidChange,
            PurchaseManager.stateDidChange, FlaccyServerStatusStore.didChange,
        ] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.render() }
            })
        }
        render()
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
        if sending != nil, service.move == nil {
            guard !service.moveLanded else { return arrive() }
            sending = nil
        }
        if sending != nil { return renderRows() }
        let situation = situation
        let board = situation == .devices ? service.board : PlayOn.Board(devices: [], own: service.localState, target: nil)
        renderHand(board)
        renderVolume()
        renderPlaces(board)
        renderElsewhere(board)
        renderMessage(situation)
        if closesWhenSettled, service.move == nil {
            closesWhenSettled = false
            closeSoon()
        }
    }

    /// The music is where it was sent: its row says so, and the popover has done its work.
    private func arrive() {
        renderRows(landed: true)
        closeSoon()
    }

    private func closeSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            self?.view.window?.close()
        }
    }

    private func renderHand(_ board: PlayOn.Board) {
        let target = service.target
        let engine = AudioPlayer.local.engine
        let track = target == nil ? engine.currentTrack : service.remoteCurrentTrack
        let isPlaying = target == nil ? engine.isPlaying : service.remotePlaying
        let device = target.map(service.name(of:)) ?? PlayOnCopy.thisDevice
        hand.apply(MacPlayOnSongView.Model(
            title: track?.title ?? device, artist: track?.artist ?? "", album: track?.albumTitle ?? "",
            place: track == nil ? String(localized: "Not playing")
                : PlayOnCopy.place(of: target.map(service.name(of:)), isPlaying: isPlaying),
            symbol: PlayOnCopy.symbol(for: target.map(service.kind(of:)) ?? PlayOnService.ownKind), isPlaying: isPlaying
        ))
        letGo.isHidden = target == nil || board.lead == .start
        stack.setCustomSpacing(letGo.isHidden ? NSStackView.useDefaultSpacing : 8, after: placesStack)
    }

    private func renderPlaces(_ board: PlayOn.Board) {
        placesHeading.isHidden = board.places.isEmpty
        placesStack.isHidden = board.places.isEmpty
        placesHeading.show(
            board.lead == .send ? PlayOnCopy.sendTitle : PlayOnCopy.startTitle, board.lead == .send ? nil : PlayOnCopy.startHint
        )
        for (id, row) in placeRows where !board.places.contains(id) {
            placesStack.removeArrangedSubview(row)
            row.removeFromSuperview()
            placeRows[id] = nil
        }
        for (index, id) in board.places.enumerated() { placesStack.place(placeRows[id] ?? makeRow(for: id), at: index) }
        renderRows()
        let first = board.lead == .start && !board.elsewhere.isEmpty ? [elsewhereHeading, elsewhereStack] : [placesHeading, placesStack, letGo]
        for (index, view) in first.enumerated() { stack.place(view, at: index + 2) }
    }

    private func renderRows(landed: Bool = false) {
        for (id, row) in placeRows {
            let isBound = sending == .some(id)
            let device = service.otherDevices.first { $0.id == id }
            let name = id.map(service.name(of:)) ?? PlayOnCopy.thisDevice
            row.apply(MacPlayOnPlaceRow.Model(
                name: name, status: id == nil ? localStatus() : device.map(service.summary(of:)) ?? String(localized: "Not playing"),
                symbol: PlayOnCopy.symbol(for: id.map(service.kind(of:)) ?? PlayOnService.ownKind),
                isPlaying: (id == nil ? service.localState : device?.state) == .playing, isComing: isBound && !landed,
                hasLanded: isBound && landed, spoken: PlayOnCopy.send(to: name)
            ))
        }
    }

    private func localStatus() -> String {
        let engine = AudioPlayer.local.engine
        guard let track = engine.currentTrack else { return String(localized: "Not playing") }
        let line = track.artist.isEmpty ? track.title : [track.title, track.artist].joinedByDots()
        return engine.isPlaying ? line : String(localized: "Paused: \(line)")
    }

    private func makeRow(for device: String?) -> MacPlayOnPlaceRow {
        let row = MacPlayOnPlaceRow()
        row.setAccessibilityIdentifier("playOn.device.\(device ?? "this")")
        row.onClick = { [weak self] in self?.send(to: device) }
        row.widthAnchor.constraint(equalToConstant: Self.width - 32).isActive = true
        placeRows[device] = row
        return row
    }

    private func renderElsewhere(_ board: PlayOn.Board) {
        elsewhereHeading.isHidden = board.elsewhere.isEmpty
        elsewhereStack.isHidden = board.elsewhere.isEmpty
        for (id, card) in cards where !board.elsewhere.contains(id) {
            elsewhereStack.removeArrangedSubview(card)
            card.removeFromSuperview()
            cards[id] = nil
        }
        for (index, id) in board.elsewhere.enumerated() {
            guard let device = service.otherDevices.first(where: { $0.id == id }) else { continue }
            let card = cards[id] ?? makeCard(for: id)
            elsewhereStack.place(card, at: index)
            let track = device.song.map(service.shelf.track(for:))
            let name = service.name(of: id)
            card.song.apply(MacPlayOnSongView.Model(
                title: track?.title ?? name, artist: track?.artist ?? "", album: track?.albumTitle ?? "",
                place: PlayOnCopy.place(of: name, isPlaying: device.state == .playing),
                symbol: PlayOnCopy.symbol(for: service.kind(of: id)), isPlaying: device.state == .playing
            ))
            card.show(isComing: service.move?.from == id, canAct: service.move == nil)
        }
    }

    private func makeCard(for device: String) -> MacPlayOnElsewhereCard {
        let card = MacPlayOnElsewhereCard(device: device)
        card.onControl = { [weak self] in self?.take(device) }
        card.onPlayHere = { [weak self] in self?.playHere(from: device) }
        card.widthAnchor.constraint(equalToConstant: Self.width - 32).isActive = true
        cards[device] = card
        return card
    }

    private func renderVolume() {
        guard service.target != nil, let level = service.remoteVolume else {
            volumeRow.isHidden = true
            return
        }
        volumeRow.isHidden = false
        if NSEvent.pressedMouseButtons == 0 { volumeSlider.doubleValue = level }
    }

    @objc private func volumeChanged() {
        service.setRemoteVolume(volumeSlider.doubleValue)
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

    private func messageActionPressed() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        let delegate = NSApp.delegate as? MacAppDelegate
        view.window?.close()
        switch situation {
        case .noServer: delegate?.showServersSettings()
        case .needsPro: delegate?.presentPaywall()
        default: break
        }
    }

    private func send(to device: String?) {
        guard service.move == nil, sending == nil else { return }
        guard service.board.lead == .send else { return take(device) }
        sending = .some(device)
        service.send(to: device)
        render()
    }

    @objc private func letGoPressed() {
        take(nil)
    }

    /// Works `device` from here, nil to come back to this Mac, and leaves all music where it is.
    private func take(_ device: String?) {
        guard service.move == nil else { return }
        service.control(device)
        settle()
    }

    private func playHere(from device: String) {
        service.bringHere(from: device)
        settle()
    }

    private func settle() {
        closesWhenSettled = true
        render()
    }
}

extension NSStackView {

    /// Puts a view at `index` of the stack. AppKit's stack view throws when asked to remove a view it does not arrange, which
    /// one made a moment ago is not yet, so only a view already in the stack is taken out first.
    fileprivate func place(_ view: NSView, at index: Int) {
        guard arrangedSubviews.firstIndex(of: view) != index else { return }
        if arrangedSubviews.contains(view) { removeArrangedSubview(view) }
        insertArrangedSubview(view, at: min(index, arrangedSubviews.count))
    }
}

/// The heading of one half of the Play On popover, with a line under it where what can be done there needs words.
private final class MacPlayOnHeading: NSStackView {

    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let hintLabel = NSTextField(wrappingLabelWithString: "")

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 2
        titleLabel.font = .systemFont(ofSize: 14, weight: .bold)
        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor
        for label in [titleLabel, hintLabel] {
            label.isSelectable = false
            label.preferredMaxLayoutWidth = 324
            addArrangedSubview(label)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ title: String, _ hint: String?) {
        titleLabel.stringValue = title
        hintLabel.stringValue = hint ?? ""
        hintLabel.isHidden = hint == nil
    }
}
