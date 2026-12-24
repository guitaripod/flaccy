import UIKit

/// The small mark after a remote song's title that says the whole song is on this device, or on its way here.
final class DownloadedMarkView: UIImageView {

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        contentMode = .center
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        isAccessibilityElement = false
        show(.downloaded)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Nil hides the mark.
    func show(_ mark: RemoteDownloadMark?) {
        isHidden = mark == nil
        guard let mark else { return }
        image = UIImage(
            systemName: mark.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        tintColor = mark == .downloaded ? QualityBadgeView.losslessDynamicTint : .flaccySecondaryLabel
    }
}
