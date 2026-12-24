import FlaccyCore
import UIKit

/// The critics' score with a star, and how many reviews it stands on.
final class DiscoverScoreView: UIStackView {

    private static let besideNumber: CGFloat = 7

    private let numberLabel = UILabel()
    private let reviewsLabel = UILabel()
    private var score = 0
    /// Whether the number of reviews stands beside the score and not under it.
    var isFlat = false {
        didSet {
            axis = isFlat ? .horizontal : .vertical
            alignment = isFlat ? .firstBaseline : .leading
            spacing = isFlat ? Self.besideNumber : 0
        }
    }

    private static func numberFont(_ traits: UITraitCollection? = nil) -> UIFont {
        UIFontMetrics(forTextStyle: .title1).scaledFont(for: .monospacedDigitSystemFont(ofSize: 34, weight: .bold), maximumPointSize: 46, compatibleWith: traits)
    }

    private static func reviewsFont(_ traits: UITraitCollection? = nil) -> UIFont {
        .scaled(.footnote, size: 13, weight: .medium, maxSize: 19, compatibleWith: traits)
    }

    /// How tall it is, with a line for the number of reviews under the score unless that is flat.
    static func height(_ traits: UITraitCollection, isFlat: Bool = false) -> CGFloat {
        numberFont(traits).lineHeight + (isFlat ? 0 : reviewsFont(traits).lineHeight)
    }

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 0
        alignment = .leading
        numberLabel.font = Self.numberFont()
        reviewsLabel.font = Self.reviewsFont()
        reviewsLabel.textColor = .flaccySecondaryLabel
        reviewsLabel.adjustsFontSizeToFitWidth = true
        reviewsLabel.minimumScaleFactor = 0.6
        for label in [numberLabel, reviewsLabel] {
            label.adjustsFontForContentSizeCategory = true
            label.setContentCompressionResistancePriority(.almostRequired, for: .horizontal)
            addArrangedSubview(label)
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: DiscoverScoreView, _) in view.write() }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(_ score: Int, reviews: String) {
        isHidden = score == 0
        self.score = score
        write()
        reviewsLabel.text = reviews
        reviewsLabel.isHidden = reviews.isEmpty
    }

    /// Writes the score behind a star about as tall as its digits.
    private func write() {
        let digits = Self.numberFont(traitCollection).capHeight
        let side = digits * 0.92
        let star = NSTextAttachment(image: UIImage(systemName: "star.fill")?.withTintColor(.systemYellow, renderingMode: .alwaysOriginal) ?? UIImage())
        star.bounds = CGRect(x: 0, y: (digits - side) / 2, width: side * 1.06, height: side)
        let text = NSMutableAttributedString(attachment: star)
        text.append(NSAttributedString(string: "\u{2009}\(score.formatted())"))
        numberLabel.attributedText = text
    }

    /// Leaves the number of reviews out of a flat one that would be wider than `room` with it, and says how wide it is.
    func fit(in room: CGFloat) -> CGFloat {
        guard !isHidden else { return 0 }
        let (number, reviews) = (numberLabel.intrinsicContentSize.width, reviewsLabel.intrinsicContentSize.width)
        guard isFlat else { return max(number, reviews) }
        reviewsLabel.isHidden = reviewsLabel.text?.isEmpty != false || number + Self.besideNumber + reviews > room
        return reviewsLabel.isHidden ? number : number + Self.besideNumber + reviews
    }
}

/// What the publications gave an album, one to a line.
final class DiscoverVerdictsView: UIStackView {

    static let lineHeight: CGFloat = 23
    private var shown: [DiscoverTodayWords.Verdict] = []

    init() {
        super.init(frame: .zero)
        axis = .vertical
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(_ verdicts: [DiscoverTodayWords.Verdict], most: Int) {
        let verdicts = Array(verdicts.prefix(max(most, 0)))
        guard verdicts != shown else { return }
        shown = verdicts
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        for verdict in verdicts { addArrangedSubview(line(verdict)) }
    }

    private func line(_ verdict: DiscoverTodayWords.Verdict) -> UIView {
        let (by, said) = (UILabel(), UILabel())
        by.text = verdict.by
        by.font = .scaled(.footnote, size: 13, weight: .regular, maxSize: 17)
        by.textColor = .flaccySecondaryLabel
        said.text = verdict.said
        said.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedDigitSystemFont(ofSize: 13, weight: .semibold), maximumPointSize: 17)
        said.textColor = .flaccyLabel
        said.setContentHuggingPriority(.required, for: .horizontal)
        said.setContentCompressionResistancePriority(.required, for: .horizontal)
        let line = UIStackView(arrangedSubviews: [by, said])
        line.spacing = 8
        line.heightAnchor.constraint(equalToConstant: Self.lineHeight).isActive = true
        return line
    }
}
