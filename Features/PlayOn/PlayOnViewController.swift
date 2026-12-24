import AVFoundation
import AVKit
import FlaccyCore
import FlaccyEngine
import UIKit

/// The Play On sheet on iPhone and iPad: this device and the person's others, what each plays, and a tap to move the music or
/// take control; the level of a device that has its own; and, when Play On cannot work yet, what it needs.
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

    private var service: PlayOnService { .shared }
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let titleLabel = WholeWordLabel()
    private let promptLabel = UILabel()
    private let thisSection = UILabel()
    private let thisRow = PlayOnDeviceRow()
    private let airPlayRow = PlayOnAirPlayRow()
    private let othersSection = UILabel()
    private let othersStack = UIStackView()
    private var otherRows: [String: PlayOnDeviceRow] = [:]
    private let volumeCard = UIView()
    private let volumeSlider = UISlider()
    private let message = PlayOnMessageView()
    private let footer = UILabel()
    private var observers: [NSObjectProtocol] = []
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

    /// A popover as tall as the list in it, up to the room the screen gives, so the volume and the note under the devices
    /// show without scrolling; a sheet keeps its detents.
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
        titleLabel.text = PlayOnCopy.title
        titleLabel.font = .scaled(.title2, size: 24, weight: .bold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityTraits = .header
        promptLabel.font = .scaled(.subheadline, size: 15, weight: .regular)
        promptLabel.textColor = .flaccySecondaryLabel
        promptLabel.adjustsFontForContentSizeCategory = true
        promptLabel.numberOfLines = 0

        for (label, text) in [(thisSection, PlayOnCopy.thisDeviceSection), (othersSection, PlayOnCopy.otherDevicesSection)] {
            label.text = text.localizedUppercase
            label.font = .scaled(.footnote, size: 13, weight: .semibold)
            label.textColor = .flaccySecondaryLabel
            label.adjustsFontForContentSizeCategory = true
            label.accessibilityTraits = .header
        }

        thisRow.accessibilityIdentifier = "playOn.device.this"
        thisRow.addAction(UIAction { [weak self] _ in self?.choose(nil) }, for: .touchUpInside)

        othersStack.axis = .vertical
        othersStack.spacing = 10

        buildVolumeCard()

        footer.text = PlayOnCopy.howItWorks
        footer.font = .scaled(.footnote, size: 13, weight: .regular)
        footer.textColor = .flaccySecondaryLabel
        footer.adjustsFontForContentSizeCategory = true
        footer.numberOfLines = 0

        message.onAction = { [weak self] in self?.messageActionTapped() }

        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [titleLabel, promptLabel, thisSection, thisRow, airPlayRow, othersSection, othersStack, volumeCard, message, footer] {
            stack.addArrangedSubview(view)
        }
        stack.setCustomSpacing(4, after: titleLabel)
        stack.setCustomSpacing(22, after: promptLabel)
        stack.setCustomSpacing(18, after: airPlayRow)
        stack.setCustomSpacing(18, after: othersStack)
        stack.setCustomSpacing(18, after: volumeCard)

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
    }

    private func buildVolumeCard() {
        volumeCard.backgroundColor = .flaccySecondaryGroupedBackground
        volumeCard.layer.cornerRadius = 18
        volumeCard.layer.cornerCurve = .continuous
        let quiet = UIImageView(image: UIImage(systemName: "speaker.fill"))
        let loud = UIImageView(image: UIImage(systemName: "speaker.wave.3.fill"))
        for icon in [quiet, loud] {
            icon.tintColor = .flaccySecondaryLabel
            icon.setContentHuggingPriority(.required, for: .horizontal)
        }
        volumeSlider.minimumValue = 0
        volumeSlider.maximumValue = 1
        volumeSlider.minimumTrackTintColor = .tintColor
        volumeSlider.accessibilityLabel = PlayOnCopy.volume
        volumeSlider.accessibilityIdentifier = "playOn.volume"
        volumeSlider.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.service.setRemoteVolume(Double(self.volumeSlider.value))
        }, for: .valueChanged)
        volumeSlider.addAction(UIAction { _ in
            UISelectionFeedbackGenerator().selectionChanged()
        }, for: [.touchUpInside, .touchUpOutside])
        let row = UIStackView(arrangedSubviews: [quiet, volumeSlider, loud])
        row.spacing = 12
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        volumeCard.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: volumeCard.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: volumeCard.trailingAnchor, constant: -16),
            row.topAnchor.constraint(equalTo: volumeCard.topAnchor, constant: 14),
            row.bottomAnchor.constraint(equalTo: volumeCard.bottomAnchor, constant: -14),
        ])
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
        let situation = situation
        let target = service.target
        promptLabel.text = prompt()
        let local = AudioPlayer.local.engine
        thisRow.apply(PlayOnDeviceRow.Model(
            name: PlayOnCopy.thisDevice,
            status: localStatus(),
            symbol: PlayOnCopy.symbol(for: PlayOnService.ownKind),
            isChosen: target == nil,
            isPlaying: local.isPlaying,
            isMovingHere: service.move?.to == service.selfID
        ))
        let reachable = situation == .devices || {
            if case .alone = situation { return true } else { return false }
        }()
        thisSection.isHidden = !reachable
        thisRow.isHidden = !reachable
        renderOthers(visible: situation == .devices)
        renderVolume()
        renderMessage(situation)
        footer.isHidden = situation != .devices
        if closesWhenSettled, service.move == nil {
            closesWhenSettled = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.dismiss(animated: true) }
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
            row.removeFromSuperview()
            otherRows[id] = nil
        }
        for (index, device) in devices.enumerated() {
            let row = otherRows[device.id] ?? makeRow(for: device.id)
            if othersStack.arrangedSubviews.firstIndex(of: row) != index {
                othersStack.insertArrangedSubview(row, at: min(index, othersStack.arrangedSubviews.count))
            }
            let isTarget = service.target == device.id
            row.apply(PlayOnDeviceRow.Model(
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

    private func makeRow(for device: String) -> PlayOnDeviceRow {
        let row = PlayOnDeviceRow()
        row.accessibilityIdentifier = "playOn.device.\(device)"
        row.addAction(UIAction { [weak self] _ in self?.choose(device) }, for: .touchUpInside)
        row.onPlayHere = { [weak self] in self?.playHere(from: device) }
        row.addInteraction(UIContextMenuInteraction(delegate: self))
        otherRows[device] = row
        return row
    }

    private func renderVolume() {
        guard service.target != nil, let level = service.remoteVolume else {
            volumeCard.isHidden = true
            return
        }
        volumeCard.isHidden = false
        if !volumeSlider.isTracking { volumeSlider.setValue(Float(level), animated: true) }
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

    private func playHere(from device: String) {
        service.bringHere(from: device)
        closesWhenSettled = true
        render()
    }

    private func choose(_ device: String?) {
        let choice = service.choice(for: device)
        service.choose(device)
        guard choice != .stay else { return }
        closesWhenSettled = true
        render()
    }
}

extension PlayOnViewController: UIContextMenuInteractionDelegate {

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let row = interaction.view as? PlayOnDeviceRow,
              let device = otherRows.first(where: { $0.value === row })?.key
        else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            var actions: [UIMenuElement] = []
            if self.service.canPlayHere(from: device) {
                actions.append(UIAction(title: PlayOnCopy.playHere, image: UIImage(systemName: PlayOnCopy.playHereSymbol)) { [weak self] _ in
                    self?.playHere(from: device)
                })
            }
            if self.service.target != device {
                actions.append(UIAction(title: PlayOnCopy.controlAction, image: UIImage(systemName: PlayOnCopy.controlSymbol)) { [weak self] _ in
                    self?.service.control(device)
                    self?.closesWhenSettled = true
                    self?.render()
                })
            }
            return actions.isEmpty ? nil : UIMenu(children: actions)
        }
    }
}

/// What the sheet says when Play On cannot list devices yet: a title, a sentence, and the one thing to do about it.
final class PlayOnMessageView: UIView {

    var onAction: (() -> Void)?
    private let titleLabel = UILabel()
    private let bodyLabel = UILabel()
    private let button = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .flaccySecondaryGroupedBackground
        layer.cornerRadius = 18
        layer.cornerCurve = .continuous

        let symbol = UIImageView(image: UIImage(systemName: PlayOnCopy.buttonSymbol))
        symbol.tintColor = .tintColor
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 30, weight: .medium)
        symbol.contentMode = .scaleAspectFit

        titleLabel.font = .scaled(.headline, size: 17, weight: .semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        bodyLabel.font = .scaled(.subheadline, size: 15, weight: .regular)
        bodyLabel.textColor = .flaccySecondaryLabel
        bodyLabel.adjustsFontForContentSizeCategory = true
        bodyLabel.textAlignment = .center
        bodyLabel.numberOfLines = 0

        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .capsule
        button.configuration = configuration
        button.addAction(UIAction { [weak self] _ in self?.onAction?() }, for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [symbol, spinner, titleLabel, bodyLabel, button])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.setCustomSpacing(16, after: bodyLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -24),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(title: String, body: String?, action: String?, busy: Bool) {
        titleLabel.text = title
        bodyLabel.text = body
        bodyLabel.isHidden = body == nil
        button.isHidden = action == nil
        button.configuration?.title = action
        if busy { spinner.startAnimating() } else { spinner.stopAnimating() }
        spinner.isHidden = !busy
    }
}

/// AirPlay and Bluetooth inside the Play On sheet, since the button that opens it stands where the AirPlay picker stood: the
/// output this device plays through, and a tap anywhere on the row opens the system's route picker.
final class PlayOnAirPlayRow: UIView {

    private let statusLabel = UILabel()
    private let picker = AVRoutePickerView(frame: .zero)
    private var observer: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .flaccySecondaryGroupedBackground
        layer.cornerRadius = 18
        layer.cornerCurve = .continuous

        let tile = UIView()
        tile.backgroundColor = .flaccyTertiaryFill
        tile.layer.cornerRadius = 12
        tile.layer.cornerCurve = .continuous
        let icon = UIImageView(image: UIImage(systemName: "airplay.audio"))
        icon.tintColor = .label
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        icon.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(icon)

        let nameLabel = UILabel()
        nameLabel.text = PlayOnCopy.airPlayRow
        nameLabel.font = .scaled(.body, size: 17, weight: .semibold)
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.numberOfLines = 2
        statusLabel.font = .scaled(.footnote, size: 13, weight: .regular)
        statusLabel.textColor = .flaccySecondaryLabel
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.numberOfLines = 2
        let labels = UIStackView(arrangedSubviews: [nameLabel, statusLabel])
        labels.axis = .vertical
        labels.spacing = 2

        let chevron = UIImageView(image: UIImage(systemName: "chevron.forward"))
        chevron.tintColor = .flaccySecondaryLabel
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        chevron.keepOwnWidth()

        let row = UIStackView(arrangedSubviews: [tile, labels, chevron])
        row.spacing = 14
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        picker.tintColor = .clear
        picker.activeTintColor = .clear
        picker.prioritizesVideoDevices = false
        picker.accessibilityLabel = PlayOnCopy.airPlayRow
        picker.accessibilityIdentifier = "playOn.airplay"
        picker.translatesAutoresizingMaskIntoConstraints = false
        addSubview(picker)

        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: 44),
            tile.heightAnchor.constraint(equalToConstant: 44),
            icon.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 68),
            picker.topAnchor.constraint(equalTo: topAnchor),
            picker.leadingAnchor.constraint(equalTo: leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: trailingAnchor),
            picker.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.showRoute() }
        }
        showRoute()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func showRoute() {
        let output = AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName
        statusLabel.text = output
        statusLabel.isHidden = output == nil
        picker.accessibilityValue = output
    }
}
