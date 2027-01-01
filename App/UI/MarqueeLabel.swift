import MidgarCore
import UIKit

final class MarqueeLabel: UIView {

    private let primaryLabel = UILabel()
    private let trailingLabel = UILabel()
    private let scrollContainer = UIView()

    /// How a title that is longer than its place runs through it: from a moment on, so far in so many seconds and then from
    /// the start again, where its next copy has come to stand.
    struct Run: Equatable {
        let began: CFTimeInterval
        let seconds: TimeInterval
        let distance: CGFloat
    }

    /// How the title runs, or nothing while it fits.
    private(set) var run: Run?
    /// The title as it stands at the start of a run.
    var runner: UIView { primaryLabel }
    /// Whether something else shows the title just now, so that it need not run here. It goes on where it would have got to.
    var runsElsewhere = false {
        didSet {
            guard runsElsewhere != oldValue else { return }
            if runsElsewhere { scrollContainer.layer.removeAnimation(forKey: Self.running) } else { showRun() }
        }
    }

    private static let gap: CGFloat = 48
    private static let pointsPerSecond: CGFloat = 30
    private static let running = "marquee"

    var text: String? {
        didSet {
            guard text != oldValue else { return }
            primaryLabel.text = text
            trailingLabel.text = text
            accessibilityLabel = text
            invalidateIntrinsicContentSize()
            restartIfNeeded()
        }
    }

    var font: UIFont {
        get { primaryLabel.font }
        set {
            primaryLabel.font = newValue
            trailingLabel.font = newValue
            invalidateIntrinsicContentSize()
            restartIfNeeded()
        }
    }

    var textColor: UIColor {
        get { primaryLabel.textColor }
        set {
            primaryLabel.textColor = newValue
            trailingLabel.textColor = newValue
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        primaryLabel.adjustsFontForContentSizeCategory = true
        trailingLabel.adjustsFontForContentSizeCategory = true
        scrollContainer.addSubview(primaryLabel)
        scrollContainer.addSubview(trailingLabel)
        addSubview(scrollContainer)
        NotificationCenter.default.addObserver(
            self, selector: #selector(restartIfNeeded),
            name: UIApplication.willEnterForegroundNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(restartIfNeeded),
            name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil
        )
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (label: MarqueeLabel, _) in
            label.invalidateIntrinsicContentSize()
            label.restartIfNeeded()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: primaryLabel.intrinsicContentSize.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let textSize = primaryLabel.intrinsicContentSize
        primaryLabel.frame = CGRect(origin: .zero, size: textSize)
        trailingLabel.frame = CGRect(
            origin: CGPoint(x: textSize.width + Self.gap, y: 0), size: textSize
        )
        scrollContainer.frame = CGRect(
            x: restingX(textWidth: textSize.width), y: 0,
            width: textSize.width * 2 + Self.gap,
            height: bounds.height
        )
        evaluateScrolling()
    }

    /// Where the text rests: at the left edge, or against the right one when it fits and the interface reads right
    /// to left. A title too long for the label starts at the left in every language, since that is where it scrolls from.
    private func restingX(textWidth: CGFloat) -> CGFloat {
        guard effectiveUserInterfaceLayoutDirection == .rightToLeft, textWidth < bounds.width else { return 0 }
        return bounds.width - textWidth
    }

    @objc private func restartIfNeeded() {
        run = nil
        scrollContainer.layer.removeAnimation(forKey: Self.running)
        setNeedsLayout()
    }

    /// Starts the looping scroll only when the text genuinely overflows and
    /// Reduce Motion is off; otherwise the label sits static with tail truncation.
    private func evaluateScrolling() {
        let overflow = primaryLabel.intrinsicContentSize.width - bounds.width
        let shouldScroll = overflow > 1 && !UIAccessibility.isReduceMotionEnabled && bounds.width > 0
        trailingLabel.isHidden = !shouldScroll
        guard shouldScroll else {
            if run != nil {
                run = nil
                scrollContainer.layer.removeAnimation(forKey: Self.running)
            }
            scrollContainer.transform = .identity
            return
        }
        guard run == nil else { return }
        let distance = primaryLabel.intrinsicContentSize.width + Self.gap
        run = Run(began: MidgarFilmPace.appTime(CACurrentMediaTime()) + 2, seconds: TimeInterval(distance / Self.pointsPerSecond) + 1.5, distance: distance)
        showRun()
    }

    private func showRun() {
        guard let run, !runsElsewhere else { return }
        let animation = CABasicAnimation(keyPath: "transform.translation.x")
        animation.preferredFrameRateRange = MidgarFrameRate.drift.range()
        animation.fromValue = 0
        animation.toValue = -run.distance
        animation.duration = run.seconds
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.repeatCount = .infinity
        animation.beginTime = scrollContainer.layer.convertTime(MidgarFilmPace.stretched(run.began), from: nil)
        animation.fillMode = .backwards
        scrollContainer.layer.add(animation, forKey: Self.running)
    }
}
