import UIKit

/// The equalizer on a phone held sideways. The screen is too low there for one
/// column, so the curve stands still at the leading side, as tall as the sheet,
/// and everything that shapes it scrolls beside it: a preset can be held and
/// its line watched at the same time.
extension EqualizerViewController {

    private static let narrowestSideways: CGFloat = 560
    private static let curveShare: CGFloat = 0.5
    private static let side: CGFloat = 20
    private static let uprightTop: CGFloat = 28
    private static let sidewaysTop: CGFloat = 16
    private static let belowTheBar: CGFloat = 12
    private static let uprightTitleSize: CGFloat = 30
    private static let sidewaysTitleSize: CGFloat = 24
    private static let modeWidth: CGFloat = 230
    private static let barHeight: CGFloat = 44

    /// The accessibility text sizes keep the one column, which gives their words the whole width.
    private var hasRoomBeside: Bool {
        traitCollection.verticalSizeClass == .compact
            && !traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            && view.bounds.width >= Self.narrowestSideways
    }

    func configureCloseButton() {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold))
        configuration.contentInsets = .zero
        configuration.baseForegroundColor = .white
        closeButton.configuration = configuration
        closeButton.accessibilityLabel = String(localized: "Close")
        closeButton.accessibilityIdentifier = "equalizer.close"
        closeButton.addAction(UIAction { [weak self] _ in
            self?.impact.impactOccurred()
            self?.dismiss(animated: true)
        }, for: .touchUpInside)
        closeCapsule.widthAnchor.constraint(equalToConstant: 44).isActive = true
    }

    /// Puts the scroll view where the page stands upright, and keeps the constraints of either way at hand.
    func prepareArrangements() {
        let safe = view.safeAreaLayoutGuide
        uprightConstraints = [
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: Self.uprightTop),
            curveHeight,
        ]
        let cardReachesDown = curveCard.bottomAnchor.constraint(equalTo: safe.bottomAnchor)
        cardReachesDown.priority = .defaultHigh + 1
        sidewaysConstraints = [
            header.topAnchor.constraint(equalTo: view.topAnchor, constant: Self.sidewaysTop),
            header.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: Self.side),
            header.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -Self.side),
            header.heightAnchor.constraint(equalToConstant: Self.barHeight),
            modeControl.widthAnchor.constraint(equalToConstant: Self.modeWidth),
            curveCard.topAnchor.constraint(equalTo: header.bottomAnchor, constant: Self.belowTheBar),
            curveCard.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: Self.side),
            curveCard.widthAnchor.constraint(equalTo: safe.widthAnchor, multiplier: Self.curveShare, constant: -Self.side),
            curveCard.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -Self.side + 6),
            cardReachesDown,
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: curveCard.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: Self.belowTheBar),
        ]
        NSLayoutConstraint.activate(uprightConstraints)
    }

    /// What stands in the one column from top to bottom. Beside the curve the presets, or the bands, and the row that
    /// compares come first, since those are what the curve is watched for and the rest is set once.
    private func pageOrder(sideways: Bool) -> [UIView] {
        let shaping = [presetsBlock, advancedBlock, actionRow]
        let level = [preampBlock, describeRow].compactMap { $0 }
        return sideways ? [statusRow] + shaping + level : [header, statusRow, modeControl, curveCard] + level + shaping
    }

    /// Lays the page out for the way the phone is held now, when that changed. The way out is on the page wherever the
    /// screen is too low for the grabber to be found at a glance.
    func arrangeForRoom() {
        closeCapsule.isHidden = traitCollection.verticalSizeClass != .compact
        let sideways = hasRoomBeside
        guard sideways != isSideways else { return }
        isSideways = sideways
        NSLayoutConstraint.deactivate(sideways ? uprightConstraints : sidewaysConstraints)
        if sideways {
            [header, curveCard].forEach(view.addSubview)
            header.takeIn(modeControl, at: header.arrangedSubviews.count - 1)
        } else {
        }
        pageOrder(sideways: sideways).forEach { stack.takeIn($0) }
        titleLabel.font = .equalizerRounded(.largeTitle, size: sideways ? Self.sidewaysTitleSize : Self.uprightTitleSize, weight: .bold)
        NSLayoutConstraint.activate(sideways ? sidewaysConstraints : uprightConstraints)
        scroll.contentOffset = .zero
    }
}
