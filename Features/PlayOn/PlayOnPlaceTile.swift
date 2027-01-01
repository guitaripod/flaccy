import AVFoundation
import AVKit
import UIKit

/// One place the music can go: the device's kind and name, and what it does now. A tap sends the music there and so does the
/// cover thrown at it; it opens up while the cover is in the air and lights when the cover is over it.
class PlayOnPlaceTile: UIControl {

    struct Model: Equatable {
        enum Arrival {
            case none
            case coming
            case landed
        }

        var name: String
        var detail: String
        var symbol: String
        var isPlaying = false
        var arrival = Arrival.none
        var spoken: String
    }

    private let disc = UIView()
    private let icon = UIImageView()
    private let nameLabel = WholeWordLabel()
    private let detailLabel = UILabel()
    private let bars = PlayOnLevelBars()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let words = UIStackView()
    private let content = UIStackView()
    private var model: Model?

    /// Whether the cover is in the air and could land here.
    var isOpen = false { didSet { if isOpen != oldValue { showState(animated: true) } } }
    /// Whether the cover is over this tile.
    var isLit = false { didSet { if isLit != oldValue { showState(animated: true) } } }

    private static let discSide: CGFloat = 46

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        backgroundColor = .flaccySecondaryGroupedBackground
        layer.cornerRadius = 20
        layer.cornerCurve = .continuous
        isAccessibilityElement = true
        accessibilityTraits = .button
        highlightsUnderPointer(cornerRadius: 20)

        disc.layer.cornerRadius = Self.discSide / 2
        icon.contentMode = .scaleAspectFit
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 20, weight: .medium)
        for view in [icon, spinner] {
            view.translatesAutoresizingMaskIntoConstraints = false
            disc.addSubview(view)
            view.centerXAnchor.constraint(equalTo: disc.centerXAnchor).isActive = true
            view.centerYAnchor.constraint(equalTo: disc.centerYAnchor).isActive = true
        }
        spinner.hidesWhenStopped = true

        nameLabel.font = .scaled(.subheadline, size: 15, weight: .semibold)
        nameLabel.setLines(2, large: 3)
        detailLabel.font = .scaled(.caption1, size: 12, weight: .regular)
        detailLabel.textColor = .flaccySecondaryLabel
        detailLabel.setLines(1, large: 2)
        for label in [nameLabel, detailLabel] { label.adjustsFontForContentSizeCategory = true }
        words.axis = .vertical
        words.spacing = 2
        words.addArrangedSubview(nameLabel)
        words.addArrangedSubview(detailLabel)

        content.addArrangedSubview(disc)
        content.addArrangedSubview(words)
        content.isUserInteractionEnabled = false
        for view in [content, bars] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            disc.widthAnchor.constraint(equalToConstant: Self.discSide),
            disc.heightAnchor.constraint(equalToConstant: Self.discSide),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            content.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -12),
            bars.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            bars.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
        stand(wide: false)
        showState(animated: false)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (tile: PlayOnPlaceTile, _) in tile.showState(animated: false) }
    }

    /// A tile as wide as the sheet reads along a line, a narrow one from top to bottom.
    func stand(wide: Bool) {
        content.axis = wide ? .horizontal : .vertical
        content.alignment = .center
        content.spacing = wide ? 14 : 8
        words.alignment = wide ? .leading : .center
        for label in [nameLabel, detailLabel] { label.textAlignment = wide ? .natural : .center }
    }

    func apply(_ model: Model) {
        guard model != self.model else { return }
        let hadLanded = self.model?.arrival == .landed
        self.model = model
        nameLabel.text = model.name
        detailLabel.text = model.detail
        detailLabel.isHidden = model.detail.isEmpty
        icon.image = UIImage(systemName: model.arrival == .landed ? "checkmark" : model.symbol)
        icon.isHidden = model.arrival == .coming
        if model.arrival == .coming { spinner.startAnimating() } else { spinner.stopAnimating() }
        bars.isHidden = !model.isPlaying
        bars.setAnimating(model.isPlaying)
        accessibilityLabel = model.spoken
        accessibilityValue = model.detail
        showState(animated: model.arrival == .landed && !hadLanded)
    }

    /// Where a cover that lands here ends, in `view`.
    func heart(in view: UIView) -> CGPoint {
        disc.convert(CGPoint(x: disc.bounds.midX, y: disc.bounds.midY), to: view)
    }

    /// Gives a little under the cover that has just landed.
    func takeTheHit() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        disc.transform = CGAffineTransform(scaleX: 1.28, y: 1.28)
        UIView.animate(withDuration: 0.5, delay: 0, usingSpringWithDamping: 0.5, initialSpringVelocity: 0, options: .allowUserInteraction) {
            self.disc.transform = .identity
        }
    }

    private func showState(animated: Bool) {
        let arrived = model?.arrival ?? .none
        let filled = isLit || arrived != .none
        let change = {
            self.disc.backgroundColor = filled ? .tintColor : .tintColor.withAlphaComponent(0.16)
            self.icon.tintColor = filled ? .flaccyOnAccent : .tintColor
            self.spinner.color = .flaccyOnAccent
            self.layer.borderWidth = self.isLit ? 2.5 : self.isOpen ? 1.5 : 0
            self.layer.borderColor = self.tintColor.withAlphaComponent(self.isLit ? 1 : 0.45).cgColor
            self.transform = self.isLit && !UIAccessibility.isReduceMotionEnabled ? CGAffineTransform(scaleX: 1.06, y: 1.06) : .identity
        }
        guard animated else { return change() }
        UIView.animate(
            withDuration: 0.32, delay: 0, usingSpringWithDamping: 0.72, initialSpringVelocity: 0,
            options: [.allowUserInteraction, .beginFromCurrentState], animations: change
        )
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        showState(animated: false)
    }

    override var isHighlighted: Bool {
        didSet {
            guard !isLit else { return }
            UIView.animate(withDuration: 0.18, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.96, y: 0.96) : .identity
                self.alpha = self.isHighlighted ? 0.85 : 1
            }
        }
    }
}

/// AirPlay and Bluetooth among the places, since the button that opens the sheet stands where the AirPlay picker stood: the
/// output this device plays through, and a tap opens the system's own picker.
final class PlayOnAirPlayTile: PlayOnPlaceTile {

    private let picker = AVRoutePickerView(frame: .zero)
    private var observer: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = false
        picker.tintColor = .clear
        picker.activeTintColor = .clear
        picker.prioritizesVideoDevices = false
        picker.accessibilityLabel = PlayOnCopy.airPlayRow
        picker.accessibilityIdentifier = "playOn.airplay"
        picker.translatesAutoresizingMaskIntoConstraints = false
        addSubview(picker)
        NSLayoutConstraint.activate([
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

    /// Opens the picker for a cover that was thrown here.
    func openPicker() {
        picker.subviews.lazy.compactMap { $0 as? UIButton }.first?.sendActions(for: .touchUpInside)
    }

    private func showRoute() {
        let output = AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName ?? ""
        apply(Model(name: PlayOnCopy.airPlayRow, detail: output, symbol: "airplay.audio", spoken: PlayOnCopy.airPlayRow))
        picker.accessibilityValue = output
    }
}
