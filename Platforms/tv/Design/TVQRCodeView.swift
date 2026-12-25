import CoreImage.CIFilterBuiltins
import UIKit

/// A code for a phone's camera, black on a white card, with the address under it for who would rather type.
final class TVQRCodeView: UIView {

    init(url: URL, side: CGFloat, caption: String? = nil) {
        super.init(frame: .zero)
        let picture = UIImageView(image: Self.image(of: url))
        picture.contentMode = .scaleAspectFit
        picture.layer.magnificationFilter = .nearest
        let card = UIView()
        card.backgroundColor = .white
        card.layer.cornerRadius = 28
        card.layer.cornerCurve = .continuous
        card.addSubview(picture)
        picture.pin(to: card, insets: NSDirectionalEdgeInsets(top: 28, leading: 28, bottom: 28, trailing: 28))
        let address = UILabel.tv(Self.typed(url), font: TVFont.caption, color: TVColor.ink, lines: 2, alignment: .center)
        let words = UILabel.tv(caption, font: TVFont.small, color: TVColor.secondInk, lines: 0, alignment: .center)
        words.isHidden = caption == nil
        let column = UIStackView.tv(.vertical, spacing: 18, alignment: .center, [card, address, words])
        addSubview(column)
        column.pin(to: self)
        NSLayoutConstraint.activate([
            card.widthAnchor.constraint(equalToConstant: side),
            card.heightAnchor.constraint(equalToConstant: side),
            address.widthAnchor.constraint(lessThanOrEqualToConstant: side + 160),
            words.widthAnchor.constraint(lessThanOrEqualToConstant: side + 160),
        ])
        isAccessibilityElement = true
        accessibilityLabel = Self.typed(url)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// An address without its scheme and last slash, as a person types it.
    static func typed(_ url: URL) -> String {
        let path = url.path.hasSuffix("/") ? String(url.path.dropLast()) : url.path
        return (url.host ?? "") + path
    }

    private static func image(of url: URL) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let picture = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: picture)
    }
}
