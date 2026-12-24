import AppKit
import FlaccyCore
import FlaccyEngine

/// The Play On popover from the transport bar: this Mac and the person's other devices, what each plays, a click to move the
/// music or take control, a right-click for the other of the two, the level of a device that has its own, and when Play On
/// cannot work yet, what it needs.
final class MacPlayOnViewController: NSViewController {

    private static let width: CGFloat = 340
    private var service: PlayOnService { .shared }
    private let stack = NSStackView()
    private let promptLabel = NSTextField(wrappingLabelWithString: "")
    private let thisSection = NSTextField(labelWithString: "")
    private let thisRow = MacPlayOnDeviceRow()
    private let othersSection = NSTextField(labelWithString: "")
    private let othersStack = NSStackView()
    private var otherRows: [String: MacPlayOnDeviceRow] = [:]
    private let volumeRow = NSStackView()
    private let volumeSlider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let message = MacPlayOnMessageView()
    private let footer = NSTextField(wrappingLabelWithString: PlayOnCopy.howItWorks)
    private var observers: [NSObjectProtocol] = []
    private var closesWhenSettled = false

    override func loadView() {
        let titleLabel = NSTextField(labelWithString: PlayOnCopy.title)
        titleLabel.font = .systemFont(ofSize: 17, weight: .bold)
        titleLabel.setAccessibilityRole(.staticText)
        promptLabel.font = .systemFont(ofSize: 12)
        promptLabel.textColor = .secondaryLabelColor
        for (label, text) in [(thisSection, PlayOnCopy.thisDeviceSection), (othersSection, PlayOnCopy.otherDevicesSection)] {
            label.stringValue = text.localizedUppercase
            label.font = .systemFont(ofSize: 10, weight: .semibold)
            label.textColor = .secondaryLabelColor
        }
        thisRow.setAccessibilityIdentifier("playOn.device.this")
        thisRow.onClick = { [weak self] in self?.choose(nil) }
        othersStack.orientation = .vertical
        othersStack.alignment = .leading
        othersStack.spacing = 4
        buildVolumeRow()
        message.onAction = { [weak self] in self?.messageActionPressed() }
        footer.font = .systemFont(ofSize: 11)
        footer.textColor = .secondaryLabelColor
        for label in [promptLabel, footer] {
            label.preferredMaxLayoutWidth = Self.width - 32
        }

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        for view in [titleLabel, promptLabel, thisSection, thisRow, othersSection, othersStack, volumeRow, message, footer] {
            stack.addArrangedSubview(view)
        }
        stack.setCustomSpacing(2, after: titleLabel)
        stack.setCustomSpacing(14, after: promptLabel)
        stack.setCustomSpacing(12, after: thisRow)
        stack.setCustomSpacing(12, after: othersStack)
        stack.setCustomSpacing(12, after: volumeRow)
        for view in [thisRow, othersStack, volumeRow, message] {
            view.widthAnchor.constraint(equalToConstant: Self.width - 32).isActive = true
        }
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
        let situation = situation
        promptLabel.stringValue = prompt()
        let engine = AudioPlayer.local.engine
        thisRow.apply(MacPlayOnDeviceRow.Model(
            name: PlayOnCopy.thisDevice,
            status: localStatus(),
            symbol: PlayOnCopy.symbol(for: PlayOnService.ownKind),
            isChosen: service.target == nil,
            isPlaying: engine.isPlaying,
            isMovingHere: service.move?.to == service.selfID
        ))
        let reachable: Bool = switch situation {
        case .devices, .alone: true
        default: false
        }
        thisSection.isHidden = !reachable
        thisRow.isHidden = !reachable
        renderOthers(visible: situation == .devices)
        renderVolume()
        renderMessage(situation)
        footer.isHidden = situation != .devices
        if closesWhenSettled, service.move == nil {
            closesWhenSettled = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                self?.view.window?.close()
            }
        }
    }

    private func prompt() -> String {
        if let move = service.move {
            return PlayOnCopy.moving(to: move.to == service.selfID ? PlayOnCopy.thisDevice : service.name(of: move.to))
        }
        return service.target.map { PlayOnCopy.playingOn(service.name(of: $0)) } ?? PlayOnCopy.prompt
    }

    private func localStatus() -> String {
        let engine = AudioPlayer.local.engine
        guard let track = engine.currentTrack else { return String(localized: "Not playing") }
        let line = track.artist.isEmpty ? track.title : [track.title, track.artist].joinedByDots()
        return engine.isPlaying ? line : String(localized: "Paused: \(line)")
    }

    private func renderOthers(visible: Bool) {
        othersSection.isHidden = !visible
        othersStack.isHidden = !visible
        let devices = visible ? service.otherDevices : []
        let ids = devices.map(\.id)
        for (id, row) in otherRows where !ids.contains(id) {
            othersStack.removeArrangedSubview(row)
            row.removeFromSuperview()
            otherRows[id] = nil
        }
        for (index, device) in devices.enumerated() {
            let row = otherRows[device.id] ?? makeRow(for: device.id)
            place(row, at: index)
            let isTarget = service.target == device.id
            row.apply(MacPlayOnDeviceRow.Model(
                name: service.name(of: device.id),
                status: service.summary(of: device),
                symbol: PlayOnCopy.symbol(for: service.kind(of: device.id)),
                isChosen: isTarget,
                isPlaying: isTarget ? service.remotePlaying : device.state == .playing,
                isMovingHere: service.move?.to == device.id,
                canPlayHere: service.canPlayHere(from: device.id)
            ))
        }
    }

    /// Puts a device's row at `index` in the list. AppKit's stack view throws when asked to remove a view it does not
    /// arrange, which a row made a moment ago is not yet, so only a row already in the list is taken out first.
    private func place(_ row: MacPlayOnDeviceRow, at index: Int) {
        let arranged = othersStack.arrangedSubviews
        guard arranged.firstIndex(of: row) != index else { return }
        if arranged.contains(row) {
            othersStack.removeArrangedSubview(row)
        }
        othersStack.insertArrangedSubview(row, at: min(index, othersStack.arrangedSubviews.count))
    }

    private func makeRow(for device: String) -> MacPlayOnDeviceRow {
        let row = MacPlayOnDeviceRow()
        row.setAccessibilityIdentifier("playOn.device.\(device)")
        row.onClick = { [weak self] in self?.choose(device) }
        row.onPlayHere = { [weak self] in self?.playHere(from: device) }
        row.onMenu = { [weak self] in self?.menu(for: device) }
        row.widthAnchor.constraint(equalToConstant: Self.width - 32).isActive = true
        otherRows[device] = row
        return row
    }

    private func menu(for device: String) -> NSMenu? {
        let menu = NSMenu()
        if service.canPlayHere(from: device) {
            menu.addItem(item(PlayOnCopy.playHere, symbol: PlayOnCopy.playHereSymbol, device: device, action: #selector(playHereChosen(_:))))
        }
        if service.target != device {
            menu.addItem(item(PlayOnCopy.controlAction, symbol: PlayOnCopy.controlSymbol, device: device, action: #selector(controlChosen(_:))))
        }
        return menu.items.isEmpty ? nil : menu
    }

    private func item(_ title: String, symbol: String, device: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = device
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    @objc private func controlChosen(_ item: NSMenuItem) {
        guard let device = item.representedObject as? String else { return }
        service.control(device)
        settle()
    }

    @objc private func playHereChosen(_ item: NSMenuItem) {
        guard let device = item.representedObject as? String else { return }
        playHere(from: device)
    }

    private func playHere(from device: String) {
        service.bringHere(from: device)
        settle()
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

    private func choose(_ device: String?) {
        let choice = service.choice(for: device)
        service.choose(device)
        guard choice != .stay else { return }
        settle()
    }

    private func settle() {
        closesWhenSettled = true
        render()
    }
}

/// One device in the Play On popover: its kind in a tile that fills with the accent when the music is on it, its name, what it
/// plays, and on the trailing edge moving bars while it plays, a check when it is chosen, or a spinner while the music
/// moves to it. Hovering lights the row, the way the desktop answers a pointer.
final class MacPlayOnDeviceRow: NSView {

    struct Model: Equatable {
        var name: String
        var status: String
        var symbol: String
        var isChosen: Bool
        var isPlaying: Bool
        var isMovingHere: Bool
        var canPlayHere = false
    }

    var onClick: (() -> Void)?
    /// The person wants this device's music on this Mac.
    var onPlayHere: (() -> Void)?
    var onMenu: (() -> NSMenu?)?
    private let tile = NSView()
    private let icon = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let bars = PlayingBarsView()
    private let check = NSImageView()
    private let spinner = NSProgressIndicator()
    private let playHere = NSButton.playHere(controlSize: .small)
    private var model: Model?
    private var isHovered = false
    private var isPressed = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        tile.wantsLayer = true
        tile.layer?.cornerRadius = 8
        tile.layer?.cornerCurve = .continuous
        icon.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        icon.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(icon)

        nameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingTail
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        for label in [nameLabel, statusLabel] {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        playHere.target = self
        playHere.action = #selector(playHerePressed)
        let labels = NSStackView(views: [nameLabel, statusLabel, playHere])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1
        labels.setCustomSpacing(6, after: statusLabel)
        labels.setHuggingPriority(.init(1), for: .horizontal)

        bars.tint = .flaccyAccent
        check.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
        check.symbolConfiguration = .init(pointSize: 16, weight: .semibold)
        check.contentTintColor = .flaccyAccent
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        let row = NSStackView(views: [tile, labels, bars, spinner, check])
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .centerY
        row.setCustomSpacing(8, after: bars)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: 32),
            tile.heightAnchor.constraint(equalToConstant: 32),
            icon.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        refreshBackground()
    }

    func apply(_ model: Model) {
        guard model != self.model else { return }
        let wasPlaying = self.model?.isPlaying ?? false
        self.model = model
        nameLabel.stringValue = model.name
        statusLabel.stringValue = model.status
        statusLabel.toolTip = model.status
        icon.image = NSImage(systemSymbolName: model.symbol, accessibilityDescription: nil)
        icon.contentTintColor = model.isChosen ? .flaccyOnAccent : .flaccyLabel
        tile.layer?.backgroundColor = (model.isChosen ? NSColor.flaccyAccent : NSColor.quaternaryLabelColor).cgColor
        check.isHidden = !model.isChosen || model.isMovingHere
        bars.isHidden = !model.isPlaying || model.isMovingHere
        spinner.isHidden = !model.isMovingHere
        if model.isMovingHere { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        if model.isPlaying != wasPlaying { bars.setPlaying(model.isPlaying) }
        setAccessibilityLabel("\(model.name), \(model.status)")
        setAccessibilitySelected(model.isChosen)
        playHere.isHidden = !model.canPlayHere
        setAccessibilityCustomActions(model.canPlayHere ? [
            NSAccessibilityCustomAction(name: PlayOnCopy.playHere) { [weak self] in
                self?.onPlayHere?()
                return true
            },
        ] : nil)
        refreshBackground()
    }

    @objc private func playHerePressed() {
        onPlayHere?()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { bars.setPlaying(model?.isPlaying ?? false) }
    }

    private func refreshBackground() {
        let chosen = model?.isChosen ?? false
        let fill: NSColor = if isPressed {
            .labelColor.withAlphaComponent(0.12)
        } else if chosen {
            .flaccyAccent.withAlphaComponent(0.14)
        } else if isHovered {
            .labelColor.withAlphaComponent(0.06)
        } else {
            .clear
        }
        layer?.backgroundColor = fill.cgColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshBackground()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        refreshBackground()
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        refreshBackground()
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        refreshBackground()
        guard inside else { return }
        onClick?()
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = onMenu?() else { return super.rightMouseDown(with: event) }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onMenu?()
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }
}

/// What the popover says when Play On cannot list devices yet: a title, a sentence, and the one thing to do about it.
final class MacPlayOnMessageView: NSView {

    var onAction: (() -> Void)?
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let bodyLabel = NSTextField(wrappingLabelWithString: "")
    private let button = NSButton(title: "", target: nil, action: nil)
    private let spinner = NSProgressIndicator()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.08).cgColor

        let symbol = NSImageView(image: NSImage(systemSymbolName: PlayOnCopy.buttonSymbol, accessibilityDescription: nil) ?? NSImage())
        symbol.symbolConfiguration = .init(pointSize: 24, weight: .medium)
        symbol.contentTintColor = .flaccyAccent
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.alignment = .center
        bodyLabel.font = .systemFont(ofSize: 12)
        bodyLabel.textColor = .secondaryLabelColor
        bodyLabel.alignment = .center
        for label in [titleLabel, bodyLabel] { label.preferredMaxLayoutWidth = 276 }
        button.bezelStyle = .push
        button.controlSize = .large
        button.keyEquivalent = "\r"
        button.target = self
        button.action = #selector(pressed)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        let stack = NSStackView(views: [symbol, spinner, titleLabel, bodyLabel, button])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.setCustomSpacing(12, after: bodyLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(title: String, body: String?, action: String?, busy: Bool) {
        titleLabel.stringValue = title
        bodyLabel.stringValue = body ?? ""
        bodyLabel.isHidden = body == nil
        button.title = action ?? ""
        button.isHidden = action == nil
        if busy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        spinner.isHidden = !busy
    }

    @objc private func pressed() { onAction?() }
}
