import AVFoundation
import MediaPlayer
import UIKit

/// This device's own volume, read and set. iOS lets an app set it only through the slider inside an `MPVolumeView`, so one
/// lies under the volume bar, on screen with nothing drawn, which also keeps the system's own volume card away while the bar
/// shows the same thing. The system looks at whether it can be seen only as it joins its window, so it joins once the player
/// is up, not with the closed player, where it counted as hidden for good.
///
/// Measured on an iPhone XS (iOS 18) and an iPad Pro (iPadOS 27): the slider holds the exact level but is missing for the
/// first moments and made again as the system pleases, and it keeps a level it was just given through a change from
/// elsewhere. `outputVolume` hears every change while the audio session is active, rounded to twentieths, and is out of date
/// while it is not. So a level comes from whichever spoke last, and a rounded echo of the level at hand is no change.
final class SystemVolume: UIView {

    /// The level changed, by the side buttons, Control Center or another app, or the output has no level to set any more.
    var onChange: (() -> Void)?

    /// Whether the slider is on screen. It leaves while another device is worked or the player is closed.
    var isInUse = false {
        didSet {
            guard isInUse != oldValue else { return }
            if isInUse {
                heard = Double(AVAudioSession.sharedInstance().outputVolume)
                addSubview(volumeView)
                setNeedsLayout()
            } else {
                volumeView.removeFromSuperview()
            }
        }
    }

    private let volumeView = SliderHost()
    /// A level set in the moments after the slider joined, before the system had made it.
    private var waiting: Double?
    private var observation: NSKeyValueObservation?
    private var heard: Double

    /// How far `outputVolume` may be from the exact level it stands for.
    private static let rounding = 0.03

    #if targetEnvironment(simulator)
    private static var simulated = 0.7
    #endif

    init() {
        heard = Double(AVAudioSession.sharedInstance().outputVolume)
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        clipsToBounds = true
        volumeView.onSlider = { [weak self] slider in self?.follow(slider) }
        observation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let rounded = change.newValue.map(Double.init) else { return }
            Task { @MainActor in self?.hear(rounded: rounded) }
        }
        for name in [AVAudioSession.routeChangeNotification, UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(outputMayHaveChanged), name: name, object: nil)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        volumeView.frame = bounds
    }

    /// Nil when what the music plays through has no level to set, such as a receiver over HDMI.
    var level: Double? {
        #if targetEnvironment(simulator)
        return Self.simulated
        #else
        return volumeView.slider?.isEnabled == false ? nil : heard
        #endif
    }

    func set(_ level: Double) {
        #if targetEnvironment(simulator)
        Self.simulated = level
        #else
        heard = level
        guard let slider = volumeView.slider else { return waiting = level }
        slider.setValue(Float(level), animated: false)
        slider.sendActions(for: .valueChanged)
        #endif
    }

    private func hear(_ level: Double) {
        guard abs(level - heard) > 0.0005 else { return }
        heard = level
        onChange?()
    }

    private func hear(rounded level: Double) {
        guard abs(level - heard) > Self.rounding else { return }
        hear(level)
    }

    /// Follows a slider the system has just made. It takes a moment to learn the level, and says so as a change.
    private func follow(_ slider: UISlider) {
        slider.addTarget(self, action: #selector(sliderMoved), for: .valueChanged)
        if let level = waiting {
            waiting = nil
            set(level)
        }
        onChange?()
    }

    @objc private func sliderMoved(_ slider: UISlider) {
        guard slider === volumeView.slider else { return }
        hear(Double(slider.value))
    }

    /// Comes on the audio session's own queue as well as the main one. The slider is asked once it has had time to hear.
    @objc nonisolated private func outputMayHaveChanged() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self else { return }
            if self.isInUse, let slider = self.volumeView.slider { self.heard = Double(slider.value) }
            self.onChange?()
        }
    }
}

/// An `MPVolumeView` that says when the system gives it a slider.
private final class SliderHost: MPVolumeView {

    var onSlider: ((UISlider) -> Void)?
    private weak var known: UISlider?

    init() {
        super.init(frame: .zero)
        let nothing = UIImage()
        setVolumeThumbImage(nothing, for: .normal)
        setMinimumVolumeSliderImage(nothing, for: .normal)
        setMaximumVolumeSliderImage(nothing, for: .normal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var slider: UISlider? {
        subviews.lazy.compactMap { $0 as? UISlider }.first
    }

    override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        if !(subview is UISlider) { subview.alpha = 0 }
        guard let slider = subview as? UISlider, slider !== known else { return }
        known = slider
        onSlider?(slider)
    }
}
