import MidgarCore
import UIKit

/// The branded loading screen shown over the app while the first launch loads the
/// library, prepares the tabs and builds Home's first frame. Its pulse runs as
/// Core Animation on the render server, so launch work on the main thread never
/// stutters it, and it fades out into Home once the page is ready.
@MainActor
final class LaunchLoadingController: UIViewController {

    private let haloOuter = UIView()
    private let haloInner = UIView()
    private let icon = UIImageView()
    private let wordmark = UILabel()
    private var didStartAnimating = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .flaccyBackground
        for halo in [haloOuter, haloInner] {
            halo.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.16)
            halo.layer.cornerRadius = 45
            halo.translatesAutoresizingMaskIntoConstraints = false
            halo.isUserInteractionEnabled = false
            view.addSubview(halo)
        }
        icon.image = UIImage(
            systemName: "waveform.circle.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 64, weight: .thin)
        )
        icon.tintColor = .systemBlue
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(icon)
        wordmark.text = "flaccy"
        wordmark.font = .boldSystemFont(ofSize: 28)
        wordmark.textColor = .flaccyLabel
        wordmark.textAlignment = .center
        wordmark.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(wordmark)
        NSLayoutConstraint.activate([
            haloOuter.centerXAnchor.constraint(equalTo: icon.centerXAnchor),
            haloOuter.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            haloOuter.widthAnchor.constraint(equalToConstant: 90),
            haloOuter.heightAnchor.constraint(equalToConstant: 90),
            haloInner.centerXAnchor.constraint(equalTo: icon.centerXAnchor),
            haloInner.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            haloInner.widthAnchor.constraint(equalToConstant: 90),
            haloInner.heightAnchor.constraint(equalToConstant: 90),
            icon.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            icon.widthAnchor.constraint(equalToConstant: 64),
            icon.heightAnchor.constraint(equalToConstant: 64),
            wordmark.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            wordmark.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 8),
            wordmark.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -43),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        startAnimatingIfNeeded()
    }

    private func startAnimatingIfNeeded() {
        guard !didStartAnimating else { return }
        didStartAnimating = true
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let breathe = CABasicAnimation(keyPath: "transform.scale")
        breathe.preferredFrameRateRange = MidgarFrameRate.ambient.range()
        breathe.fromValue = 0.96
        breathe.toValue = 1.04
        breathe.duration = 1.3
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        icon.layer.add(breathe, forKey: "breathe")
        addRipple(to: haloInner, delay: 0)
        addRipple(to: haloOuter, delay: 0.8)
    }

    private func addRipple(to halo: UIView, delay: CFTimeInterval) {
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.72
        scale.toValue = 1.42
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0.9
        opacity.toValue = 0
        let group = CAAnimationGroup()
        group.preferredFrameRateRange = MidgarFrameRate.ambient.range()
        group.animations = [scale, opacity]
        group.duration = 1.6
        group.repeatCount = .infinity
        group.beginTime = CACurrentMediaTime() + delay
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        halo.layer.add(group, forKey: "ripple")
    }

    func fadeOut() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let duration: TimeInterval = UIAccessibility.isReduceMotionEnabled ? 0.2 : 0.32
            UIView.animate(
                withDuration: duration, delay: 0,
                options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]
            ) {
                self.view.alpha = 0
            } completion: { _ in
                continuation.resume()
            }
        }
    }
}
