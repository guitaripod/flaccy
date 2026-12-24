import FlaccyCore
import UIKit

/// What today's album stands on: its own cover in a blur, darkened for white words to be read on it, over the colour the
/// cover is mostly in until it has come.
final class DiscoverGround: UIImageView {

    /// A cover in its blur, and how light that came out.
    private struct Wash: Sendable {
        var image: UIImage
        var light: Double
    }

    private let shade = CAGradientLayer()
    private var blurring: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        contentMode = .scaleAspectFill
        clipsToBounds = true
        darken(for: 0)
        layer.addSublayer(shade)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit { blurring?.cancel() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.frame = bounds
        CATransaction.commit()
    }

    /// Takes on the colour of a cover, as the catalogue writes it, and lets go of the picture of another.
    func show(_ colour: UInt32, isAnother: Bool) {
        backgroundColor = colour == 0 ? .darkGray : UIColor(cover: colour)
        guard isAnother else { return }
        blurring?.cancel()
        image = nil
        darken(for: CoverLight.of(colour))
    }

    /// Lays as much black over the cover's colours as they are light, and always more at the foot.
    private func darken(for light: Double) {
        let needed = Discover.Wash.shade(light)
        shade.colors = [0.3, 0.62].map { UIColor.black.withAlphaComponent(max($0, needed)).cgColor }
    }

    /// Lays a cover, blurred, behind the words. It is made once for a cover, away from the main thread.
    func take(_ cover: UIImage) {
        blurring?.cancel()
        blurring = Task { [weak self] in
            guard let wash = await Self.wash(cover), !Task.isCancelled, let self else { return }
            darken(for: wash.light)
            fadeIn(wash.image)
        }
    }

    @concurrent
    nonisolated private static func wash(_ cover: UIImage) async -> Wash? {
        CoverBlur.blurred(cover).map { Wash(image: $0, light: $0.cgImage.map(CoverLight.of) ?? 0) }
    }
}
