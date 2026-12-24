import FlaccyCore
import MidgarUI
import UIKit

/// The head of an album's page: its cover, who made it, what the critics gave it, where it stands with the person, and what
/// can be done with it. It stands on a phone and lies where there is room, and there it stays while the columns under it
/// scroll.
final class DiscoverAlbumHeader: UIView {

    static let lyingCover: CGFloat = 200

    let cover = DiscoverCoverView(radius: 14)
    private let shadow = UIView()
    private let titleLabel = UILabel()
    private let artistButton = UIButton(configuration: .plain())
    private let factsLabel = UILabel()
    private let genresLabel = UILabel()
    private let standingLabel = UILabel()
    private let score = DiscoverScoreView()
    private let actions = DiscoverActionRow()
    private let words = UIStackView()
    private var arranged: [NSLayoutConstraint] = []
    private var lies: Bool?
    private var side: CGFloat = 0
    private var facts: [String] = []

    /// The album's name, which the bar takes over once this one has gone under it.
    var heading: UIView { titleLabel }

    var onArtist: (() -> Void)?
    var onMain: (() -> Void)? {
        get { actions.onMain }
        set { actions.onMain = newValue }
    }
    var onGet: ((UIView) -> Void)? {
        get { actions.onGet }
        set { actions.onGet = newValue }
    }
    var onPreview: (() -> Void)? {
        get { actions.onPreview }
        set { actions.onPreview = newValue }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.font = .scaled(.title1, size: 28, weight: .bold, maxSize: 42)
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityTraits = .header
        factsLabel.font = .scaled(.subheadline, size: 15, weight: .regular, maxSize: 23)
        genresLabel.font = .scaled(.subheadline, size: 15, weight: .regular, maxSize: 23)
        standingLabel.font = .scaled(.subheadline, size: 15, weight: .semibold, maxSize: 23)
        for label in [titleLabel, factsLabel, genresLabel, standingLabel] {
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .white
            label.numberOfLines = 0
        }
        factsLabel.textColor = .white.withAlphaComponent(0.7)
        genresLabel.textColor = .white.withAlphaComponent(0.7)
        artistButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 0, bottom: 6, trailing: 0)
        artistButton.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.scaled(.title3, size: 20, weight: .semibold, maxSize: 30)
            return attributes
        }
        artistButton.addAction(UIAction { [weak self] _ in self?.onArtist?() }, for: .touchUpInside)
        words.axis = .vertical
        words.addArrangedSubview(titleLabel)
        words.addArrangedSubview(artistButton)
        words.addArrangedSubview(factsLabel)
        words.addArrangedSubview(genresLabel)
        words.addArrangedSubview(standingLabel)
        words.setCustomSpacing(2, after: factsLabel)
        words.setCustomSpacing(6, after: genresLabel)
        shadow.layer.shadowColor = UIColor.black.cgColor
        shadow.layer.shadowOpacity = 0.4
        shadow.layer.shadowRadius = 24
        shadow.layer.shadowOffset = CGSize(width: 0, height: 12)
        for view in [shadow, words, score, actions] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        score.setContentHuggingPriority(.required, for: .horizontal)
        cover.translatesAutoresizingMaskIntoConstraints = false
        shadow.addSubview(cover)
        NSLayoutConstraint.activate([
            cover.topAnchor.constraint(equalTo: shadow.topAnchor), cover.leadingAnchor.constraint(equalTo: shadow.leadingAnchor),
            cover.trailingAnchor.constraint(equalTo: shadow.trailingAnchor), cover.bottomAnchor.constraint(equalTo: shadow.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        showFacts()
    }

    private func showFacts() {
        let line = DiscoverCopy.line(facts) { line in
            words.bounds.width == 0 || (line as NSString).size(withAttributes: [.font: factsLabel.font as Any]).width <= words.bounds.width
        }
        if factsLabel.text != line { factsLabel.text = line }
    }

    /// Stands or lies in a page `width` wide.
    func arrange(lies: Bool, width: CGFloat) {
        let side = lies ? Self.lyingCover : min(max(width * 0.62, 180), 320).rounded()
        guard lies != self.lies || side != self.side else { return }
        (self.lies, self.side) = (lies, side)
        NSLayoutConstraint.deactivate(arranged)
        words.alignment = lies ? .leading : .center
        score.alignment = lies ? .trailing : .center
        for label in [titleLabel, factsLabel, genresLabel, standingLabel] { label.textAlignment = lies ? .natural : .center }
        arranged = [shadow.topAnchor.constraint(equalTo: topAnchor), shadow.widthAnchor.constraint(equalToConstant: side), shadow.heightAnchor.constraint(equalToConstant: side)]
        arranged += lies ? lying : standing
        NSLayoutConstraint.activate(arranged)
    }

    private var standing: [NSLayoutConstraint] {
        [
            shadow.centerXAnchor.constraint(equalTo: centerXAnchor),
            words.topAnchor.constraint(equalTo: shadow.bottomAnchor, constant: 18),
            words.leadingAnchor.constraint(equalTo: leadingAnchor), words.trailingAnchor.constraint(equalTo: trailingAnchor),
            score.topAnchor.constraint(equalTo: words.bottomAnchor, constant: 10), score.centerXAnchor.constraint(equalTo: centerXAnchor),
            actions.topAnchor.constraint(equalTo: score.bottomAnchor, constant: 16),
            actions.centerXAnchor.constraint(equalTo: centerXAnchor), actions.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            actions.bottomAnchor.constraint(equalTo: bottomAnchor),
        ]
    }

    private var lying: [NSLayoutConstraint] {
        let lowest = heightAnchor.constraint(equalToConstant: 0)
        lowest.priority = .defaultLow
        return [
            lowest,
            shadow.leadingAnchor.constraint(equalTo: leadingAnchor), shadow.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            words.topAnchor.constraint(equalTo: topAnchor), words.leadingAnchor.constraint(equalTo: shadow.trailingAnchor, constant: 24),
            words.trailingAnchor.constraint(equalTo: score.leadingAnchor, constant: -24),
            score.topAnchor.constraint(equalTo: topAnchor), score.trailingAnchor.constraint(equalTo: trailingAnchor),
            actions.topAnchor.constraint(greaterThanOrEqualTo: words.bottomAnchor, constant: 12),
            actions.leadingAnchor.constraint(equalTo: words.leadingAnchor), actions.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            actions.bottomAnchor.constraint(equalTo: bottomAnchor), actions.bottomAnchor.constraint(greaterThanOrEqualTo: shadow.bottomAnchor),
        ]
    }

    func show(_ model: DiscoverAlbumModel, accent: UIColor) {
        let (album, details) = (model.album, model.details)
        cover.show(album, side: side)
        titleLabel.text = album.title
        artistButton.configuration?.title = album.credit
        artistButton.configuration?.baseForegroundColor = accent
        artistButton.accessibilityHint = String(localized: "Go to Artist")
        facts = DiscoverCopy.facts(album, details)
        showFacts()
        genresLabel.text = model.world.map { world in album.genres.map { world.catalog.genres[$0].name }.joinedByDots() }
        genresLabel.isHidden = genresLabel.text?.isEmpty != false
        let standing = DiscoverCopy.standing(model.standing, of: album.songs)
        standingLabel.text = standing
        standingLabel.textColor = accent
        standingLabel.isHidden = standing == nil
        let reviews = max(details?.critics?.count ?? 0, album.reviews)
        score.show(album.score, reviews: reviews > 0 ? DiscoverCopy.reviews(reviews) : "")
        actions.show(model.standing, canPreview: !model.clips.isEmpty, isPreviewing: model.isPlaying, canGet: model.isToBeBettered)
    }
}
