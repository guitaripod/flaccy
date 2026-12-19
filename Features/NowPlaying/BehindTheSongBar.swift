import UIKit

/// The strip pinned over Behind the Song once its cards cover the player: the song in one line, play and pause, and the
/// way back down, so reading never takes the controls out of reach.
final class BehindTheSongBar: UIView {

    static let height: CGFloat = 60
    static let gap: CGFloat = 8

    var onPlayPause: (() -> Void)?
    var onBack: (() -> Void)?

    private let glass = LiquidGlass.view(cornerRadius: BehindTheSongBar.height / 2)
    private let artwork = UIImageView()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let header = UIControl()
    private let playPause = UIButton(type: .system)
    private let back = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 18
        layer.shadowOffset = CGSize(width: 0, height: 6)
        accessibilityIdentifier = "behindTheSong.bar"
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        buildHeader()
        buildButtons()
        let row = UIStackView(arrangedSubviews: [header, playPause, back])
        row.spacing = 2
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(row)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: Self.height),
            row.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -8),
            row.centerYAnchor.constraint(equalTo: glass.contentView.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildHeader() {
        artwork.contentMode = .scaleAspectFill
        artwork.clipsToBounds = true
        artwork.layer.cornerRadius = 20
        artwork.backgroundColor = UIColor.white.withAlphaComponent(0.1)
        artwork.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold), maximumPointSize: 20)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        artistLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13, weight: .regular), maximumPointSize: 17)
        artistLabel.adjustsFontForContentSizeCategory = true
        artistLabel.textColor = UIColor.white.withAlphaComponent(0.65)
        let texts = UIStackView(arrangedSubviews: [titleLabel, artistLabel])
        texts.axis = .vertical
        texts.spacing = 0
        let stack = UIStackView(arrangedSubviews: [artwork, texts])
        stack.spacing = 10
        stack.alignment = .center
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(stack)
        NSLayoutConstraint.activate([
            artwork.widthAnchor.constraint(equalToConstant: 40),
            artwork.heightAnchor.constraint(equalToConstant: 40),
            stack.topAnchor.constraint(equalTo: header.topAnchor),
            stack.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: header.trailingAnchor),
        ])
        header.isAccessibilityElement = true
        header.accessibilityTraits = .button
        header.accessibilityHint = BehindTheSongCopy.backToPlayer
        header.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.onBack?()
        }, for: .touchUpInside)
    }

    private func buildButtons() {
        playPause.tintColor = .white
        playPause.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            self?.onPlayPause?()
        }, for: .touchUpInside)
        back.tintColor = .white
        back.setImage(UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .bold)), for: .normal)
        back.accessibilityLabel = BehindTheSongCopy.backToPlayer
        back.accessibilityIdentifier = "behindTheSong.back"
        back.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.onBack?()
        }, for: .touchUpInside)
        for button in [playPause, back] {
            button.setContentHuggingPriority(.required, for: .horizontal)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 44),
                button.heightAnchor.constraint(equalToConstant: 44),
            ])
        }
        setPlaying(false)
    }

    func show(title: String, artist: String, artwork image: UIImage?) {
        titleLabel.text = title
        artistLabel.text = artist
        artwork.image = image
        header.accessibilityLabel = [title, artist].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    func setPlaying(_ playing: Bool) {
        let image = UIImage(systemName: playing ? "pause.fill" : "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .bold))
        playPause.setImage(image, for: .normal)
        playPause.accessibilityLabel = playing ? String(localized: "Pause") : String(localized: "Play")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: Self.height / 2).cgPath
    }
}
