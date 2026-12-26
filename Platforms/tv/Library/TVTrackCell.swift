import FlaccyCore
import FlaccyEngine
import MidgarCore
import UIKit

/// A song in a list: its number or its cover, its name, whose it is when the page does not say so, and how long it lasts. The
/// one that plays shows moving bars where its number was.
final class TVTrackCell: TVPlatterCell {

    static let reuseID = "track"

    nonisolated struct Content: Hashable, Sendable {
        var number: String?
        var cover: TVCover?
        var title: String
        var subtitle: String?
        var length: String
        var isCurrent = false
        var isPlaying = false
        var isLoved = false
        var isAway = false
    }

    private let number = UILabel.tv(font: TVFont.clock, color: TVColor.secondInk, alignment: .center)
    private let bars = TVPlayingBarsView()
    private let cover = TVCoverView(side: 64, corner: 8, liftsOnFocus: false)
    private let titleLabel = UILabel.tv(font: TVFont.body)
    private let subtitleLabel = UILabel.tv(font: TVFont.small, color: TVColor.secondInk)
    private let heart = UIImageView(image: UIImage(systemName: "heart.fill"))
    private let length = UILabel.tv(font: TVFont.clock, color: TVColor.secondInk, alignment: .trailing)
    private var content: Content?

    override init(frame: CGRect) {
        super.init(frame: frame)
        let lead = UIView()
        lead.add(cover, number, bars)
        heart.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        for view in [heart, length] {
            view.setContentHuggingPriority(.required, for: .horizontal)
            view.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        let words = UIStackView.tv(.vertical, spacing: 0, [titleLabel, subtitleLabel])
        let row = UIStackView.tv(.horizontal, spacing: 24, alignment: .center, [lead, words, heart, length])
        platter.addSubview(row)
        row.pin(to: platter, insets: .init(top: 0, leading: 18, bottom: 0, trailing: 32))
        NSLayoutConstraint.activate([
            lead.widthAnchor.constraint(equalToConstant: 72),
            lead.heightAnchor.constraint(equalToConstant: 72),
            cover.centerXAnchor.constraint(equalTo: lead.centerXAnchor),
            cover.centerYAnchor.constraint(equalTo: lead.centerYAnchor),
            number.centerXAnchor.constraint(equalTo: lead.centerXAnchor),
            number.centerYAnchor.constraint(equalTo: lead.centerYAnchor),
            bars.centerXAnchor.constraint(equalTo: lead.centerXAnchor),
            bars.centerYAnchor.constraint(equalTo: lead.centerYAnchor),
            bars.widthAnchor.constraint(equalToConstant: 34),
            bars.heightAnchor.constraint(equalToConstant: 30),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ content: Content) {
        UIView.performWithoutAnimation {
            fill(with: content)
            layoutIfNeeded()
        }
    }

    /// Runs outside the list's own animation, like the filling of a `TVOptionCell`.
    private func fill(with content: Content) {
        self.content = content
        number.text = content.number
        number.isHidden = content.isCurrent || content.cover != nil
        cover.isHidden = content.cover == nil
        cover.alpha = content.isCurrent ? 0.4 : 1
        if let shown = content.cover { cover.show(shown) }
        bars.isHidden = !content.isCurrent
        bars.isMoving = content.isCurrent && content.isPlaying
        titleLabel.text = content.title
        subtitleLabel.text = content.subtitle
        subtitleLabel.isHidden = content.subtitle?.isEmpty ?? true
        heart.isHidden = !content.isLoved
        length.text = content.length
        platter.alpha = content.isAway ? 0.45 : 1
        accessibilityLabel = [content.title, content.subtitle].compactMap { $0 }.joined(separator: ", ")
        accessibilityValue = [
            content.isCurrent ? String(localized: "Now playing") : nil, content.isLoved ? String(localized: "Loved") : nil,
        ].compactMap { $0 }.joined(separator: ", ")
        accessibilityTraits = content.isCurrent ? [.button, .selected] : .button
        repaint()
    }

    override func paint(focused: Bool) {
        let isCurrent = content?.isCurrent ?? false
        titleLabel.textColor = focused ? TVColor.focusedInk : isCurrent ? TVColor.accent : TVColor.ink
        titleLabel.font = isCurrent || focused ? TVFont.bodyBold : TVFont.body
        subtitleLabel.textColor = focused ? TVColor.focusedSecondInk : TVColor.secondInk
        number.textColor = focused ? TVColor.focusedSecondInk : TVColor.secondInk
        length.textColor = focused ? TVColor.focusedSecondInk : TVColor.secondInk
        heart.tintColor = TVColor.love
        bars.tintColor = focused && content?.cover == nil ? TVColor.focusedInk : content?.cover == nil ? TVColor.accent : TVColor.ink
    }
}

/// Three bars that rise and fall while the song in the row plays.
final class TVPlayingBarsView: UIView {

    private let bars = (0..<3).map { _ in CALayer() }

    var isMoving = false {
        didSet { if isMoving != oldValue { restart() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        bars.forEach(layer.addSublayer)
        NotificationCenter.default.addObserver(self, selector: #selector(restart), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width / 5
        for (index, bar) in bars.enumerated() {
            bar.anchorPoint = CGPoint(x: 0.5, y: 1)
            bar.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height)
            bar.position = CGPoint(x: width * (CGFloat(index) * 2 + 0.5), y: bounds.height)
            bar.cornerRadius = width / 3
        }
        restart()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        bars.forEach { $0.backgroundColor = tintColor.cgColor }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        tintColorDidChange()
        restart()
    }

    @objc private func restart() {
        for (index, bar) in bars.enumerated() {
            bar.removeAllAnimations()
            bar.transform = CATransform3DMakeScale(1, [0.45, 0.8, 0.6][index], 1)
            guard isMoving, window != nil, !UIAccessibility.isReduceMotionEnabled else { continue }
            let animation = CAKeyframeAnimation(keyPath: "transform.scale.y")
            animation.preferredFrameRateRange = MidgarFrameRate.drift.range()
            animation.values = [[0.3, 1, 0.5, 0.8, 0.3], [0.9, 0.4, 1, 0.3, 0.9], [0.5, 0.8, 0.3, 1, 0.5]][index]
            animation.duration = [1.1, 0.9, 1.3][index]
            animation.repeatCount = .infinity
            bar.add(animation, forKey: "move")
        }
    }
}

extension TVTrackCell.Content {

    /// A song as a list shows it now.
    @MainActor
    init(_ track: Track, number: String? = nil, cover: TVCover? = nil, subtitle: String?) {
        let player = AudioPlayer.shared
        let isCurrent = player.currentTrack.map { $0.fileURL == track.fileURL } ?? false
        self.init(
            number: number, cover: cover, title: track.title, subtitle: subtitle, length: Self.clock(track.duration), isCurrent: isCurrent,
            isPlaying: isCurrent && player.isPlaying, isLoved: LovedTracksService.shared.isLoved(track: track),
            isAway: track.isUnavailableOffline
        )
    }

    static func clock(_ seconds: TimeInterval) -> String {
        guard seconds > 0 else { return "" }
        let time = Duration.seconds(seconds.rounded())
        return time.formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}
