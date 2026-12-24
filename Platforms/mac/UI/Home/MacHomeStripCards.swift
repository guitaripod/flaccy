import AppKit
import FlaccyCore

/// A low card on Home that says how much room its words and numbers need, so that the page knows whether two of them can
/// stand side by side.
protocol MacHomeStripCard: NSView {

    /// The narrowest the card may be with its heading, its numbers and its button whole.
    var leastWidth: CGFloat { get }

    /// Arranges the card for `width` points, leaving out what only decorates it where that takes the room of its words.
    func fit(in width: CGFloat)
}

/// The low cards of Home, side by side where each of them has the room it needs, else one under the other.
final class MacHomeStrip: NSStackView {

    private let cards: [MacHomeStripCard]
    private var acrossThePage: [NSLayoutConstraint] = []

    init(_ cards: [MacHomeStripCard]) {
        self.cards = cards
        super.init(frame: .zero)
        distribution = .fillEqually
        spacing = 16
        cards.forEach(addArrangedSubview)
        acrossThePage = cards.map { $0.widthAnchor.constraint(equalTo: widthAnchor) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func fit(in width: CGFloat) {
        let share = (width - spacing * CGFloat(cards.count - 1)) / CGFloat(cards.count)
        let beside = cards.allSatisfy { $0.leastWidth <= share }
        orientation = beside ? .horizontal : .vertical
        acrossThePage.forEach { $0.isActive = !beside }
        cards.forEach { $0.fit(in: beside ? share : width) }
    }
}

/// "On this day in 2023": the album played most on today's date in an earlier
/// year, with a Play button.
final class MacHomeMemoryCard: MacHomeSurfaceView, MacHomeStripCard {

    static let height: CGFloat = 64

    /// An album's name and artist are cut like everywhere else, but not before they had this much.
    private static let shortestLine: CGFloat = 170

    let leastWidth: CGFloat

    init(memory: HomeFeed.Memory, onOpen: @escaping () -> Void, onPlay: @escaping () -> Void) {
        let headline = NSTextField(labelWithString: HomeCopy.onThisDayHeadline(memory.pick))
        headline.font = .systemFont(ofSize: 12, weight: .semibold)
        headline.textColor = .secondaryLabelColor
        headline.lineBreakMode = .byTruncatingTail
        let line = NSTextField(labelWithString: HomeCopy.onThisDayLine(memory.pick))
        line.font = .systemFont(ofSize: 13, weight: .semibold)
        line.textColor = .labelColor
        line.lineBreakMode = .byTruncatingTail
        let play = MacHomeFilledButton(title: HomeCopy.play, symbol: "play.fill", height: 28)
        let words = max(headline.intrinsicContentSize.width, min(line.intrinsicContentSize.width, Self.shortestLine))
        leastWidth = 12 + 40 + 12 + words + 12 + play.fittingSize.width + 14
        super.init(cornerRadius: 14)
        let cover = MacHomeCoverView(cornerRadius: 8)
        cover.show(MacHomeCoverView.Subject(albums: [memory.album], seed: memory.album.id, playlistID: nil))
        cover.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cover)

        for label in [headline, line] {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.toolTip = label.stringValue
        }
        let text = NSStackView(views: [headline, line])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        text.translatesAutoresizingMaskIntoConstraints = false
        addSubview(text)

        play.onClick = onPlay
        play.translatesAutoresizingMaskIntoConstraints = false
        addSubview(play)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            cover.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            cover.centerYAnchor.constraint(equalTo: centerYAnchor),
            cover.widthAnchor.constraint(equalToConstant: 40),
            cover.heightAnchor.constraint(equalToConstant: 40),
            text.leadingAnchor.constraint(equalTo: cover.trailingAnchor, constant: 12),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            text.trailingAnchor.constraint(lessThanOrEqualTo: play.leadingAnchor, constant: -12),
            play.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            play.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        onClick = onOpen
        speak(as: .button, "\(HomeCopy.onThisDayHeadline(memory.pick)). \(HomeCopy.onThisDayLine(memory.pick))")
        offer(HomeCopy.play, onPlay)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func fit(in width: CGFloat) {}
}

/// "This week": hours listened, how the plays moved against the week before,
/// a seven-bar spark and a link into Recap.
final class MacHomeWeekCard: MacHomeSurfaceView, MacHomeStripCard {

    let leastWidth: CGFloat

    private let spark = MacHomeSparkView()
    private let recap = MacHomeLinkButton(title: HomeCopy.openRecap, size: 12)

    init(week: WeekGlance, onOpenRecap: @escaping () -> Void) {
        let heading = NSTextField(labelWithString: HomeCopy.thisWeek)
        heading.font = .systemFont(ofSize: 12, weight: .semibold)
        heading.textColor = .secondaryLabelColor

        let listening = NSTextField(labelWithString: HomeCopy.listening(week.seconds))
        listening.font = .systemFont(ofSize: 15, weight: .bold)
        listening.textColor = .labelColor
        listening.setContentCompressionResistancePriority(.required, for: .horizontal)

        var detail: [NSView] = [listening]
        if let delta = HomeCopy.delta(week.playsDelta) {
            let change = NSTextField(labelWithString: delta)
            change.font = .systemFont(ofSize: 12, weight: .semibold)
            change.textColor = Self.color(for: week.playsDelta)
            change.setContentCompressionResistancePriority(.required, for: .horizontal)
            detail.append(change)
        }
        let plays = NSTextField(labelWithString: HomeCopy.plays(week.plays))
        plays.font = .systemFont(ofSize: 12)
        plays.textColor = .secondaryLabelColor
        plays.lineBreakMode = .byTruncatingTail
        plays.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.append(plays)
        let detailRow = NSStackView(views: detail)
        detailRow.orientation = .horizontal
        detailRow.alignment = .firstBaseline
        detailRow.spacing = 8

        let text = NSStackView(views: [heading, detailRow])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        text.translatesAutoresizingMaskIntoConstraints = false
        leastWidth = 16 + text.fittingSize.width + 16 + MacHomeSparkView.size.width + 16
        super.init(cornerRadius: 14)
        addSubview(text)

        spark.daily = week.daily
        recap.onClick = onOpenRecap
        let extras = NSStackView(views: [spark, recap])
        extras.orientation = .horizontal
        extras.alignment = .centerY
        extras.spacing = 16
        extras.translatesAutoresizingMaskIntoConstraints = false
        addSubview(extras)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: MacHomeMemoryCard.height),
            text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            text.trailingAnchor.constraint(lessThanOrEqualTo: extras.leadingAnchor, constant: -16),
            spark.widthAnchor.constraint(equalToConstant: MacHomeSparkView.size.width),
            spark.heightAnchor.constraint(equalToConstant: MacHomeSparkView.size.height),
            extras.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            extras.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        onClick = onOpenRecap
        speak(as: .button, "\(HomeCopy.thisWeek). \(HomeCopy.listening(week.seconds)), \(HomeCopy.plays(week.plays))")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The whole card opens Recap, so the link that says so is the first to go, and the bars follow it.
    func fit(in width: CGFloat) {
        recap.isHidden = width < leastWidth + 16 + recap.fittingSize.width
        spark.isHidden = width < leastWidth
    }

    private static func color(for delta: PeriodDelta) -> NSColor {
        switch delta {
        case .up, .new: MacColors.words(in: .systemGreen)
        case .down: MacColors.words(in: .systemOrange)
        case .even, .none: .secondaryLabelColor
        }
    }
}
