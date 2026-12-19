import AVKit
import FlaccyCore
import UIKit

/// The player's route control. Without a Flaccy Server it is the AirPlay picker as always; once one is connected it becomes
/// the Play On button, whose sheet holds AirPlay too, so where the music plays is chosen in one place without a new capsule
/// crowding the row. While another device plays, it wears that device's symbol and its capsule lights.
final class PlayOnRouteButton: UIView {

    var onPlayOn: (() -> Void)?
    private let routePicker = AVRoutePickerView(frame: .zero)
    private let button = UIButton(type: .system)
    private var observers: [NSObjectProtocol] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        routePicker.tintColor = .white.withAlphaComponent(0.7)
        routePicker.activeTintColor = .white
        routePicker.prioritizesVideoDevices = false
        routePicker.accessibilityLabel = "AirPlay"
        routePicker.accessibilityIdentifier = "player.action.airplay"
        button.tintColor = .white.withAlphaComponent(0.7)
        button.accessibilityIdentifier = "player.action.playOn"
        button.accessibilityHint = PlayOnCopy.buttonHint
        button.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.onPlayOn?()
        }, for: .touchUpInside)
        for view in [routePicker, button] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: topAnchor),
                view.leadingAnchor.constraint(equalTo: leadingAnchor),
                view.trailingAnchor.constraint(equalTo: trailingAnchor),
                view.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        let center = NotificationCenter.default
        for name in [PlayOnService.didChange, FlaccyServerStatusStore.didChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { refresh() }
    }

    /// The action row's Move earlier and Move later, carried by both controls so VoiceOver offers them on whichever shows.
    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get { button.accessibilityCustomActions }
        set {
            button.accessibilityCustomActions = newValue
            routePicker.accessibilityCustomActions = newValue
        }
    }

    /// Whether the button stands for Play On: a Flaccy Server is connected, so the person's other devices can be listed.
    static var offersPlayOn: Bool {
        ServerSyncService.engine.connectedServer != nil
    }

    private func refresh() {
        let offers = Self.offersPlayOn
        routePicker.isHidden = offers
        button.isHidden = !offers
        let service = PlayOnService.shared
        let target = offers ? service.target : nil
        let symbol = target.map { PlayOnCopy.symbol(for: service.kind(of: $0)) } ?? PlayOnCopy.buttonSymbol
        let configuration = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        button.setImage(UIImage(systemName: symbol, withConfiguration: configuration), for: .normal)
        button.tintColor = target == nil ? .white.withAlphaComponent(0.7) : .white
        button.accessibilityLabel = PlayOnCopy.title
        button.accessibilityValue = target.map { PlayOnCopy.playingOn(service.name(of: $0)) } ?? PlayOnCopy.thisDevice
        (superview as? GlassCapsule)?.setActive(target != nil, animated: window != nil)
    }
}
