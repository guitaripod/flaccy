import FlaccyCore
import UIKit

/// The cover of an album nobody has a picture of: its name and its artist on a colour of its own, so a wall of albums has no
/// holes. Too small for words it carries a note.
final class DiscoverBlankCover: UIView {

    /// The narrowest cover words are read on.
    private static let leastForWords: CGFloat = 96

    private let words = UILabel()
    private let note = UIImageView(image: UIImage(systemName: "music.note"))

    override class var layerClass: AnyClass { CAGradientLayer.self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        words.numberOfLines = 0
        words.lineBreakMode = .byWordWrapping
        words.setContentCompressionResistancePriority(.fittingSizeLevel, for: .vertical)
        note.tintColor = .white.withAlphaComponent(0.5)
        note.contentMode = .scaleAspectFit
        for view in [words, note] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            words.topAnchor.constraint(equalTo: topAnchor, constant: 12), words.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            words.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12), words.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -34),
            note.centerXAnchor.constraint(equalTo: centerXAnchor), note.centerYAnchor.constraint(equalTo: centerYAnchor),
            note.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.36), note.heightAnchor.constraint(equalTo: note.widthAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ album: Discover.Album, side: CGFloat) {
        let hue = CGFloat(Self.hash(album.id) % 360) / 360
        let gradient = layer as? CAGradientLayer
        gradient?.colors = [
            UIColor(hue: hue, saturation: 0.5, brightness: 0.52, alpha: 1).cgColor,
            UIColor(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.58, brightness: 0.26, alpha: 1).cgColor,
        ]
        gradient?.startPoint = .zero
        gradient?.endPoint = CGPoint(x: 1, y: 1)
        words.isHidden = side < Self.leastForWords
        note.isHidden = !words.isHidden
        words.attributedText = Self.words(album, side: side)
    }

    private static func words(_ album: Discover.Album, side: CGFloat) -> NSAttributedString {
        let text = NSMutableAttributedString(string: album.title, attributes: [
            .font: UIFont.systemFont(ofSize: (side * 0.105).rounded(), weight: .bold), .foregroundColor: UIColor.white,
        ])
        text.append(NSAttributedString(string: "\n\(album.credit)", attributes: [
            .font: UIFont.systemFont(ofSize: (side * 0.08).rounded(), weight: .medium), .foregroundColor: UIColor.white.withAlphaComponent(0.72),
        ]))
        return text
    }

    private static func hash(_ id: String) -> UInt64 {
        id.utf8.reduce(1_469_598_103_934_665_603) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }
}
