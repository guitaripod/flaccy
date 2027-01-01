import UIKit

/// Music that is on another device: the cover, the song and the device, and under them the two things that can be done with it,
/// working it from here or moving it here.
final class PlayOnElsewhereCard: UIView {

    struct Model: Equatable {
        var title: String
        var artist: String
        var album: String
        var place: String
        var symbol: String
        var isPlaying: Bool
        var isComing: Bool
        var canAct: Bool
    }

    var onControl: (() -> Void)?
    var onPlayHere: (() -> Void)?
    private let cover = PlayOnCoverView()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let placeIcon = UIImageView()
    private let placeLabel = UILabel()
    private let bars = PlayOnLevelBars()
    private let words = UIStackView()
    private let control = WholeWordButton(type: .system)
    private let playHere = WholeWordButton(type: .system)
    private var model: Model?

    init(device: String) {
        super.init(frame: .zero)
        build()
        control.accessibilityIdentifier = "playOn.control.\(device)"
        playHere.accessibilityIdentifier = "playOn.playHere.\(device)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        backgroundColor = .flaccySecondaryGroupedBackground
        layer.cornerRadius = 20
        layer.cornerCurve = .continuous

        cover.layer.cornerRadius = 10
        titleLabel.font = .scaled(.body, size: 17, weight: .semibold)
        titleLabel.setLines(1, large: 3)
        artistLabel.font = .scaled(.footnote, size: 13, weight: .regular)
        artistLabel.textColor = .flaccySecondaryLabel
        artistLabel.setLines(1, large: 2)
        placeLabel.font = .scaled(.footnote, size: 13, weight: .semibold)
        placeLabel.textColor = .flaccySecondaryLabel
        placeLabel.setLines(2, large: 3)
        for label in [titleLabel, artistLabel, placeLabel] { label.adjustsFontForContentSizeCategory = true }
        placeIcon.tintColor = .flaccySecondaryLabel
        placeIcon.preferredSymbolConfiguration = .init(font: .scaled(.footnote, size: 13, weight: .semibold))
        placeIcon.keepOwnWidth()

        let place = UIStackView(arrangedSubviews: [placeIcon, placeLabel, bars])
        place.spacing = 6
        place.alignment = .center
        words.axis = .vertical
        words.alignment = .leading
        words.spacing = 2
        for view in [titleLabel, artistLabel, place] { words.addArrangedSubview(view) }
        words.isAccessibilityElement = true
        let song = UIStackView(arrangedSubviews: [cover, words])
        song.alignment = .center
        song.standByTextSize(apart: 12)

        dress(control, title: PlayOnCopy.control, symbol: PlayOnCopy.controlSymbol)
        control.addAction(UIAction { [weak self] _ in self?.onControl?() }, for: .touchUpInside)
        dress(playHere, title: PlayOnCopy.playHere, symbol: PlayOnCopy.playHereSymbol)
        playHere.addAction(UIAction { [weak self] _ in self?.onPlayHere?() }, for: .touchUpInside)
        let buttons = UIStackView(arrangedSubviews: [control, playHere])
        buttons.distribution = .fillEqually
        buttons.standByTextSize(apart: 10)

        let stack = UIStackView(arrangedSubviews: [song, buttons])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            cover.widthAnchor.constraint(equalToConstant: 60),
            cover.heightAnchor.constraint(equalToConstant: 60),
            control.heightAnchor.constraint(equalTo: playHere.heightAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
        ])
    }

    private func dress(_ button: WholeWordButton, title: String, symbol: String) {
        var configuration = UIButton.Configuration.tinted()
        configuration.cornerStyle = .capsule
        configuration.title = title
        configuration.image = UIImage(systemName: symbol)
        configuration.imagePadding = 5
        configuration.preferredSymbolConfigurationForImage = .init(pointSize: 14, weight: .semibold)
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 11, leading: 6, bottom: 11, trailing: 6)
        button.titleFont = { .scaled(.subheadline, size: 15, weight: .semibold) }
        button.symbolYields = true
        button.configuration = configuration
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
        control.isEnabled = model.canAct
        playHere.isEnabled = model.canAct
        playHere.configuration?.showsActivityIndicator = model.isComing
        words.accessibilityLabel = [model.title, model.artist].filter { !$0.isEmpty }.joinedByDots()
        words.accessibilityValue = model.place
        cover.show(album: model.album, artist: model.artist)
    }
}
