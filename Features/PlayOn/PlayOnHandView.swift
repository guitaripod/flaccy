import UIKit

/// The music in hand at the top of the Play On sheet: its cover, which can be thrown at a device, the song, and where it plays.
/// While that is another device, its volume stands under the song.
final class PlayOnHandView: UIView {

    struct Model: Equatable {
        var title: String
        var artist: String
        var album: String
        var hasMusic: Bool
        var place: String
        var symbol: String
        var isPlaying: Bool
        var showsVolume: Bool
    }

    let cover = PlayOnCoverView()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let placeIcon = UIImageView()
    private let placeLabel = UILabel()
    private let bars = PlayOnLevelBars()
    private let volume = VolumeControl(place: .playOnCard)
    private let volumeCard = UIView()
    private let words = UIStackView()
    private var model: Model?

    private static let coverSide: CGFloat = 92

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        cover.layer.cornerRadius = 14
        cover.accessibilityIdentifier = "playOn.cover"

        titleLabel.font = .scaled(.title3, size: 20, weight: .bold)
        titleLabel.setLines(2, large: 3)
        artistLabel.font = .scaled(.subheadline, size: 15, weight: .regular)
        artistLabel.textColor = .flaccySecondaryLabel
        artistLabel.setLines(1, large: 2)
        placeLabel.font = .scaled(.footnote, size: 13, weight: .semibold)
        placeLabel.textColor = .tintColor
        placeLabel.setLines(2, large: 3)
        for label in [titleLabel, artistLabel, placeLabel] { label.adjustsFontForContentSizeCategory = true }
        placeIcon.tintColor = .tintColor
        placeIcon.preferredSymbolConfiguration = .init(font: .scaled(.footnote, size: 13, weight: .semibold))
        placeIcon.keepOwnWidth()

        let place = UIStackView(arrangedSubviews: [placeIcon, placeLabel, bars])
        place.spacing = 6
        place.alignment = .center
        words.axis = .vertical
        words.alignment = .leading
        words.spacing = 2
        for view in [titleLabel, artistLabel, place] { words.addArrangedSubview(view) }
        words.setCustomSpacing(8, after: artistLabel)
        words.isAccessibilityElement = true

        let row = UIStackView(arrangedSubviews: [cover, words])
        row.alignment = .center
        row.standByTextSize(apart: 16)

        volumeCard.backgroundColor = .flaccySecondaryGroupedBackground
        volumeCard.layer.cornerRadius = 18
        volumeCard.layer.cornerCurve = .continuous
        volume.bar.accessibilityIdentifier = "playOn.volume"
        volume.translatesAutoresizingMaskIntoConstraints = false
        volumeCard.addSubview(volume)

        let stack = UIStackView(arrangedSubviews: [row, volumeCard])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            cover.widthAnchor.constraint(equalToConstant: Self.coverSide),
            cover.heightAnchor.constraint(equalToConstant: Self.coverSide),
            volume.leadingAnchor.constraint(equalTo: volumeCard.leadingAnchor, constant: 16),
            volume.trailingAnchor.constraint(equalTo: volumeCard.trailingAnchor, constant: -16),
            volume.topAnchor.constraint(equalTo: volumeCard.topAnchor, constant: 4),
            volume.bottomAnchor.constraint(equalTo: volumeCard.bottomAnchor, constant: -4),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    func apply(_ model: Model) {
        guard model != self.model else { return }
        self.model = model
        titleLabel.text = model.title
        artistLabel.text = model.artist
        artistLabel.isHidden = model.artist.isEmpty
        placeLabel.text = model.place
        placeIcon.image = UIImage(systemName: model.symbol)
        bars.isHidden = !model.isPlaying
        bars.setAnimating(model.isPlaying)
        volumeCard.isHidden = !model.showsVolume
        words.accessibilityLabel = [model.title, model.artist].filter { !$0.isEmpty }.joinedByDots()
        words.accessibilityValue = model.place
        if model.hasMusic {
            cover.show(album: model.album, artist: model.artist)
        } else {
            cover.show(symbol: model.symbol)
        }
    }
}
