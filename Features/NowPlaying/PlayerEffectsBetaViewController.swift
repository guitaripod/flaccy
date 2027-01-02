import MidgarBoardUI
import UIKit

/// The sheet behind the word Beta: what the player's effects are, how they are drawn, and the choice of one.
final class PlayerEffectsBetaViewController: UIViewController {

    private static let fittingDetent = UISheetPresentationController.Detent.Identifier("playerEffects.fitting")
    private static let topInset: CGFloat = 36
    private static let bottomInset: CGFloat = 24
    private static let side: CGFloat = 24
    private static let formSheetWidth: CGFloat = 480
    private static let symbolColumn: CGFloat = 30

    private let stack = UIStackView()
    private let choice = UIStackView()
    private let footnote = UILabel()

    static func present(from presenter: UIViewController) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let controller = PlayerEffectsBetaViewController()
        controller.modalPresentationStyle = .formSheet
        controller.sheetPresentationController.map(controller.fit)
        presenter.present(controller, animated: true)
    }

    private func fit(_ sheet: UISheetPresentationController) {
        sheet.detents = [.custom(identifier: Self.fittingDetent) { [weak self] context in
            min(self?.fittedHeight() ?? context.maximumDetentValue, context.maximumDetentValue)
        }]
        sheet.prefersGrabberVisible = true
        sheet.prefersEdgeAttachedInCompactHeight = true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .flaccyGroupedBackground
        view.accessibilityIdentifier = "playerEffects.sheet"
        build()
        showChoice()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(choiceDidChange), name: PlayerEffectSetting.didChange, object: nil)
        center.addObserver(self, selector: #selector(choiceDidChange), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let height = fittedHeight()
        guard preferredContentSize.height != height else { return }
        preferredContentSize = CGSize(width: Self.formSheetWidth, height: height)
        sheetPresentationController?.invalidateDetents()
    }

    private func fittedHeight() -> CGFloat {
        let width = (view.bounds.width > 0 ? view.bounds.width : Self.formSheetWidth) - 2 * Self.side
        let size = stack.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        )
        return ceil(size.height) + Self.topInset + Self.bottomInset
    }

    private func build() {
        stack.axis = .vertical
        stack.spacing = 20
        stack.addArrangedSubview(makeHead())
        stack.addArrangedSubview(makeText(PlayerEffectCopy.lead, style: .body, color: .flaccySecondaryLabel))
        stack.addArrangedSubview(makeChoiceCard())
        stack.addArrangedSubview(makePoint("cpu", PlayerEffectCopy.metalTitle, PlayerEffectCopy.metal))
        stack.addArrangedSubview(makePoint("waveform", PlayerEffectCopy.soundTitle, PlayerEffectCopy.sound))
        stack.addArrangedSubview(makePoint("sparkles", PlayerEffectCopy.betaTitle, PlayerEffectCopy.betaText))
        stack.addArrangedSubview(makeReportButton())
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: Self.topInset),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -Self.bottomInset),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: Self.side),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -Self.side),
        ])
    }

    private func makeHead() -> UIView {
        let title = WholeWordLabel()
        title.text = PlayerEffectCopy.panelTitle
        title.font = .scaled(.title2, size: 24, weight: .bold)
        title.adjustsFontForContentSizeCategory = true
        title.numberOfLines = 0
        title.accessibilityTraits = .header
        let head = UIStackView(arrangedSubviews: [title, PaddedBadgeLabel.beta()])
        let isLarge = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        head.axis = isLarge ? .vertical : .horizontal
        head.alignment = isLarge ? .leading : .center
        head.spacing = 10
        if !isLarge { head.addArrangedSubview(UIView()) }
        return head
    }

    private func makeText(_ text: String, style: UIFont.TextStyle, color: UIColor, weight: UIFont.Weight = .regular) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: UIFont.preferredFont(
            forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)
        ).pointSize, weight: weight))
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = 0
        return label
    }

    private func makePoint(_ symbol: String, _ title: String, _ text: String) -> UIView {
        let icon = UIImageView(image: UIImage(systemName: symbol))
        icon.tintColor = .tintColor
        icon.contentMode = .center
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .title3, scale: .medium)
        icon.isAccessibilityElement = false
        icon.widthAnchor.constraint(greaterThanOrEqualToConstant: 30).isActive = true
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        let words = UIStackView(arrangedSubviews: [
            makeText(title, style: .headline, color: .flaccyLabel, weight: .semibold),
            makeText(text, style: .subheadline, color: .flaccySecondaryLabel),
        ])
        words.axis = .vertical
        words.spacing = 3
        let row = UIStackView(arrangedSubviews: [icon, words])
        row.alignment = .top
        row.spacing = 14
        row.isAccessibilityElement = true
        row.accessibilityLabel = "\(title). \(text)"
        return row
    }

    private func makeChoiceCard() -> UIView {
        choice.axis = .vertical
        choice.backgroundColor = .flaccySecondaryGroupedBackground
        choice.layer.themedCornerRadius = 16
        choice.layer.cornerCurve = .continuous
        choice.clipsToBounds = true
        footnote.font = .preferredFont(forTextStyle: .footnote)
        footnote.adjustsFontForContentSizeCategory = true
        footnote.textColor = .flaccySecondaryLabel
        footnote.numberOfLines = 0
        let group = UIStackView(arrangedSubviews: [choice, footnote])
        group.axis = .vertical
        group.spacing = 8
        return group
    }

    @objc private func choiceDidChange() {
        showChoice()
        guard UIAccessibility.isVoiceOverRunning else { return }
        UIAccessibility.post(notification: .layoutChanged, argument: choice.arrangedSubviews.first { $0.accessibilityTraits.contains(.selected) })
    }

    private func showChoice() {
        choice.arrangedSubviews.forEach { $0.removeFromSuperview() }
        PlayerEffectSetting.makeChoices().map(makeChoiceButton).forEach(choice.addArrangedSubview)
        footnote.text = PlayerEffectCopy.footer
    }

    private func makeChoiceButton(_ action: UIAction) -> UIButton {
        let isChosen = action.state == .on
        var configuration = UIButton.Configuration.plain()
        let image = action.image?.applyingSymbolConfiguration(UIImage.SymbolConfiguration(textStyle: .body, scale: .large))
        let slack = max(0, UIFontMetrics(forTextStyle: .body).scaledValue(for: Self.symbolColumn) - (image?.size.width ?? 0))
        configuration.image = image
        configuration.imagePadding = 10 + slack / 2
        configuration.title = action.title
        configuration.baseForegroundColor = .flaccyLabel
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 13, leading: 14 + slack / 2, bottom: 13, trailing: 48)
        let button = UIButton(configuration: configuration, primaryAction: action)
        button.configuration = configuration
        button.contentHorizontalAlignment = .leading
        button.isEnabled = !action.attributes.contains(.disabled)
        button.accessibilityIdentifier = action.accessibilityIdentifier
        button.accessibilityTraits = isChosen ? [.button, .selected] : .button
        guard isChosen else { return button }
        let tick = UIImageView(image: UIImage(systemName: "checkmark"))
        tick.tintColor = .tintColor
        tick.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .body, scale: .medium)
        tick.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(tick)
        NSLayoutConstraint.activate([
            tick.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            tick.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -16),
        ])
        return button
    }

    private func makeReportButton() -> UIButton {
        var configuration = UIButton.Configuration.gray()
        configuration.title = MidgarBugBoard.title
        configuration.image = UIImage(systemName: MidgarBugBoard.symbolName)
        configuration.imagePadding = 8
        configuration.cornerStyle = .large
        configuration.buttonSize = .large
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            MidgarBugBoard.open(from: self)
        })
        button.titleLabel?.numberOfLines = 0
        button.accessibilityIdentifier = "playerEffects.report"
        return button
    }
}

extension PaddedBadgeLabel {

    /// The small word that marks the player's effects as a beta.
    static func beta() -> PaddedBadgeLabel {
        let label = PaddedBadgeLabel()
        label.text = PlayerEffectCopy.beta
        label.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .semibold))
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .tintColor
        label.backgroundColor = UIColor.tintColor.withAlphaComponent(0.14)
        label.layer.themedCornerRadius = 9
        label.layer.masksToBounds = true
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }
}
