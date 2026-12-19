import FlaccyCore
import MidgarCore
import UIKit

/// The sheet that removes every song stored on this iPhone or iPad: what goes and how much room it takes, how much of it a
/// server already holds with the move to it one tap away, the downloads that can go too, a confirmation, and what it did.
final class RemoveLocalMusicViewController: UIViewController, UIAdaptivePresentationControllerDelegate {

    private let stack = UIStackView()
    private var includesDownloads = false
    private var observers: [NSObjectProtocol] = []
    private var shownPhase: LocalMusicRemoval.Phase?
    private var isClosing = false
    private let selection = UISelectionFeedbackGenerator()
    private let impact = UIImpactFeedbackGenerator(style: .medium)
    private let notification = UINotificationFeedbackGenerator()

    init() {
        super.init(nibName: nil, bundle: nil)
        if let sheet = sheetPresentationController {
            sheet.detents = [.custom(identifier: Self.fittingDetent) { [weak self] context in
                min(self?.fittedHeight() ?? context.maximumDetentValue, context.maximumDetentValue)
            }]
            sheet.prefersGrabberVisible = true
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func present(from presenter: UIViewController) {
        let controller = RemoveLocalMusicViewController()
        presenter.present(controller, animated: true)
        controller.presentationController?.delegate = controller
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .flaccyGroupedBackground
        view.accessibilityIdentifier = "removeLocalMusic.sheet"
        layoutStack()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: LocalMusicRemoval.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.render() }
        })
        observers.append(center.addObserver(forName: Library.didUpdateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.measureAgainIfShowingInventory() }
        })
        let removal = LocalMusicRemoval.shared
        if !removal.isRemoving {
            removal.reset()
            Task { await removal.prepare() }
        }
        render()
    }

    deinit {
        MainActor.assumeIsolated {
            observers.forEach(NotificationCenter.default.removeObserver)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        fitSheet()
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        isClosing = true
        LocalMusicRemoval.shared.reset()
    }

    /// A move to a server, finished from the sheet stacked on this one, changes what is stored here.
    private func measureAgainIfShowingInventory() {
        guard !isClosing else { return }
        switch LocalMusicRemoval.shared.phase {
        case .ready, .checking: Task { await LocalMusicRemoval.shared.prepare() }
        default: break
        }
    }

    private func layoutStack() {
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        view.addSubview(scroll)
        scroll.addSubview(stack)
        let readable = view.readableContentGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: Self.topInset),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -Self.bottomInset),
            stack.leadingAnchor.constraint(equalTo: readable.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: readable.trailingAnchor, constant: -8),
        ])
    }

    private func render() {
        let phase = LocalMusicRemoval.shared.phase
        guard phase != shownPhase else { return }
        playHaptic(for: phase)
        shownPhase = phase
        isModalInPresentation = phase == .removing
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch phase {
        case .idle, .checking:
            renderWorking(LocalMusicRemovalCopy.checking)
        case .ready(let inventory) where inventory.isEmpty:
            renderMessage(symbol: "checkmark.circle", tint: .flaccySecondaryLabel, text: LocalMusicRemovalCopy.nothing)
        case .ready(let inventory):
            renderInventory(inventory)
        case .unavailable(let reason):
            renderMessage(symbol: "info.circle", tint: .flaccySecondaryLabel, text: reason)
        case .removing:
            renderWorking(LocalMusicRemovalCopy.removing)
        case .finished(let summary):
            renderFinished(summary)
        case .failed(let summary):
            renderFailed(summary)
        }
        fitSheet()
        UIAccessibility.post(notification: .screenChanged, argument: stack.arrangedSubviews.first)
    }

    private static let fittingDetent = UISheetPresentationController.Detent.Identifier("removeLocalMusic.fitting")
    private static let topInset: CGFloat = 36
    private static let bottomInset: CGFloat = 28
    private static let formSheetWidth: CGFloat = 540

    /// The sheet is as tall as what it says, on a phone and in an iPad's form sheet alike, up to the full height, where it scrolls.
    private func fitSheet() {
        view.layoutIfNeeded()
        if traitCollection.horizontalSizeClass == .regular {
            preferredContentSize = CGSize(width: Self.formSheetWidth, height: fittedHeight())
        }
        guard let sheet = sheetPresentationController else { return }
        sheet.animateChanges { sheet.invalidateDetents() }
    }

    private func fittedHeight() -> CGFloat {
        let margins = view.directionalLayoutMargins.leading + view.directionalLayoutMargins.trailing + 16
        let width = traitCollection.horizontalSizeClass == .regular
            ? Self.formSheetWidth - margins
            : (stack.bounds.width > 0 ? stack.bounds.width : view.readableContentGuide.layoutFrame.width - 16)
        let size = stack.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        )
        let laidOut = traitCollection.horizontalSizeClass == .compact && stack.bounds.width > 0 ? stack.bounds.height : 0
        return ceil(laidOut > 0 ? laidOut : size.height) + Self.topInset + Self.bottomInset
    }

    private func playHaptic(for phase: LocalMusicRemoval.Phase) {
        switch phase {
        case .finished: notification.notificationOccurred(.success)
        case .failed: notification.notificationOccurred(.error)
        default: break
        }
    }

    private func renderWorking(_ text: String) {
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.startAnimating()
        stack.addArrangedSubview(spinner)
        stack.addArrangedSubview(label(text, style: .body, color: .flaccySecondaryLabel, centered: true, identifier: "removeLocalMusic.working"))
    }

    private func renderInventory(_ inventory: LocalMusicInventory) {
        let downloadsOnly = !inventory.holdsLocalMusic
        stack.addArrangedSubview(badge(symbol: "trash.fill", tint: .systemRed))
        stack.addArrangedSubview(heading(LocalMusicRemovalCopy.title))
        if downloadsOnly {
            stack.addArrangedSubview(label(LocalMusicRemovalCopy.nothing, style: .body, identifier: "removeLocalMusic.lead"))
        } else {
            stack.addArrangedSubview(label(
                LocalMusicRemovalCopy.lead(songs: inventory.songs, bytes: inventory.bytes, toTrash: inventory.toTrash),
                style: .body, identifier: "removeLocalMusic.lead"
            ))
            if let cover = inventory.cover {
                stack.addArrangedSubview(coverCard(cover))
                if cover.onlyHere > 0 { stack.addArrangedSubview(warning(LocalMusicRemovalCopy.onlyHere(songs: cover.onlyHere))) }
            } else {
                stack.addArrangedSubview(warning(LocalMusicRemovalCopy.noServer))
            }
        }
        if inventory.downloadSongs > 0 {
            stack.addArrangedSubview(downloadsCard(inventory, locked: downloadsOnly))
        }
        stack.addArrangedSubview(label(LocalMusicRemovalCopy.stays, style: .footnote, color: .flaccySecondaryLabel))
        stack.setCustomSpacing(28, after: stack.arrangedSubviews.last!)
        let title = downloadsOnly
            ? LocalMusicRemovalCopy.removeDownloadsButton
            : LocalMusicRemovalCopy.removeButton(songs: inventory.songs)
        let remove = filledButton(title, tint: .systemRed, identifier: "removeLocalMusic.remove") { [weak self] in
            self?.confirm(inventory, includingDownloads: downloadsOnly || (self?.includesDownloads ?? false))
        }
        stack.addArrangedSubview(remove)
        stack.addArrangedSubview(plainButton(LocalMusicRemovalCopy.cancel, identifier: "removeLocalMusic.cancel") { [weak self] in
            self?.close()
        })
    }

    private func coverCard(_ cover: LocalMusicInventory.ServerCover) -> UIView {
        let card = UIView()
        card.backgroundColor = .flaccySecondaryGroupedBackground
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        let text = label(LocalMusicRemovalCopy.onServer(songs: cover.songs, server: cover.serverName), style: .subheadline, identifier: "removeLocalMusic.cover")
        var configuration = UIButton.Configuration.tinted()
        configuration.title = LocalMusicRemovalCopy.moveFirst(server: cover.serverName)
        configuration.image = UIImage(systemName: "server.rack")
        configuration.imagePadding = 8
        configuration.cornerStyle = .large
        configuration.baseForegroundColor = .systemIndigo
        configuration.baseBackgroundColor = .systemIndigo
        let move = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.impact.impactOccurred()
            ServerMoveViewController.present(serverID: cover.serverID, from: self)
        })
        move.accessibilityIdentifier = "removeLocalMusic.moveFirst"
        move.titleLabel?.numberOfLines = 0
        let content = UIStackView(arrangedSubviews: [text, move])
        content.axis = .vertical
        content.spacing = 12
        content.alignment = .leading
        content.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
        ])
        return card
    }

    private func downloadsCard(_ inventory: LocalMusicInventory, locked: Bool) -> UIView {
        let card = UIView()
        card.backgroundColor = .flaccySecondaryGroupedBackground
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        let toggle = UISwitch()
        toggle.isOn = locked || includesDownloads
        toggle.isEnabled = !locked
        toggle.accessibilityIdentifier = "removeLocalMusic.downloads"
        toggle.addAction(UIAction { [weak self, weak toggle] _ in
            guard let self, let toggle else { return }
            self.selection.selectionChanged()
            self.includesDownloads = toggle.isOn
        }, for: .valueChanged)
        let detail = LocalMusicRemovalCopy.downloadsDetail(songs: inventory.downloadSongs, bytes: inventory.downloadBytes)
        let texts = UIStackView(arrangedSubviews: [
            label(LocalMusicRemovalCopy.downloadsTitle, style: .headline),
            label(detail, style: .footnote, color: .flaccySecondaryLabel),
        ])
        texts.axis = .vertical
        texts.spacing = 2
        texts.isAccessibilityElement = false
        let row = UIStackView(arrangedSubviews: [texts, toggle])
        row.alignment = .center
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        toggle.setContentCompressionResistancePriority(.required, for: .horizontal)
        toggle.accessibilityLabel = LocalMusicRemovalCopy.downloadsTitle
        toggle.accessibilityValue = detail
        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
        ])
        return card
    }

    /// Asks once more, in the system's own words for a destructive step, before anything is removed.
    private func confirm(_ inventory: LocalMusicInventory, includingDownloads: Bool) {
        impact.impactOccurred()
        let downloadsOnly = !inventory.holdsLocalMusic
        let alert = UIAlertController(
            title: downloadsOnly ? LocalMusicRemovalCopy.removeDownloadsButton : LocalMusicRemovalCopy.confirmTitle(songs: inventory.songs),
            message: LocalMusicRemovalCopy.confirmMessage(toTrash: inventory.toTrash && !downloadsOnly),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: LocalMusicRemovalCopy.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: LocalMusicRemovalCopy.confirmAction, style: .destructive) { _ in
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            Task { await LocalMusicRemoval.shared.start(inventory, includingDownloads: includingDownloads) }
        })
        alert.view.accessibilityIdentifier = "removeLocalMusic.confirm"
        present(alert, animated: true)
    }

    private func renderFinished(_ summary: LocalMusicRemovalSummary) {
        stack.addArrangedSubview(badge(symbol: "checkmark.circle.fill", tint: .systemGreen))
        stack.addArrangedSubview(heading(LocalMusicRemovalCopy.finishedHeading(summary)))
        for line in LocalMusicRemovalCopy.summaryLines(summary) {
            stack.addArrangedSubview(label(line, style: .body, identifier: "removeLocalMusic.summary"))
        }
        stack.setCustomSpacing(28, after: stack.arrangedSubviews.last!)
        stack.addArrangedSubview(filledButton(ServerMoveCopy.done, identifier: "removeLocalMusic.done") { [weak self] in self?.close() })
    }

    private func renderFailed(_ summary: LocalMusicRemovalSummary) {
        stack.addArrangedSubview(badge(symbol: "exclamationmark.triangle.fill", tint: .systemOrange))
        stack.addArrangedSubview(heading(LocalMusicRemovalCopy.failedTitle))
        stack.addArrangedSubview(label(LocalMusicRemovalCopy.notRemoved(items: summary.failed), style: .body, identifier: "removeLocalMusic.failure"))
        if let failure = summary.failure {
            stack.addArrangedSubview(label(failure, style: .footnote, color: .flaccySecondaryLabel, identifier: "removeLocalMusic.reason"))
        }
        stack.setCustomSpacing(28, after: stack.arrangedSubviews.last!)
        stack.addArrangedSubview(filledButton(ServerMoveCopy.tryAgain, identifier: "removeLocalMusic.tryAgain") { [weak self] in
            self?.impact.impactOccurred()
            LocalMusicRemoval.shared.reset()
            Task { await LocalMusicRemoval.shared.prepare() }
        })
        stack.addArrangedSubview(plainButton(ServerMoveCopy.done, identifier: "removeLocalMusic.done") { [weak self] in self?.close() })
    }

    private func renderMessage(symbol: String, tint: UIColor, text: String) {
        stack.addArrangedSubview(badge(symbol: symbol, tint: tint))
        stack.addArrangedSubview(label(text, style: .body, centered: true, identifier: "removeLocalMusic.message"))
        stack.setCustomSpacing(28, after: stack.arrangedSubviews.last!)
        stack.addArrangedSubview(filledButton(ServerMoveCopy.done, identifier: "removeLocalMusic.done") { [weak self] in self?.close() })
    }

    private func close() {
        isClosing = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        LocalMusicRemoval.shared.reset()
        dismiss(animated: true)
    }

    private func warning(_ text: String) -> UIView {
        let icon = UIImageView(image: UIImage(systemName: "exclamationmark.triangle.fill"))
        icon.tintColor = .systemOrange
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .subheadline)
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        let text = label(text, style: .subheadline, identifier: "removeLocalMusic.warning")
        let row = UIStackView(arrangedSubviews: [icon, text])
        row.alignment = .firstBaseline
        row.spacing = 8
        row.isAccessibilityElement = true
        row.accessibilityLabel = text.text
        return row
    }

    private func badge(symbol: String, tint: UIColor) -> UIView {
        let configuration = UIImage.SymbolConfiguration(pointSize: 30, weight: .semibold)
        let image = UIImageView(image: UIImage(systemName: symbol, withConfiguration: configuration))
        image.tintColor = tint
        image.contentMode = .center
        image.translatesAutoresizingMaskIntoConstraints = false
        let circle = UIView()
        circle.backgroundColor = tint.withAlphaComponent(0.14)
        circle.layer.themedCornerRadius = 32
        circle.translatesAutoresizingMaskIntoConstraints = false
        circle.addSubview(image)
        let holder = UIView()
        holder.addSubview(circle)
        holder.isAccessibilityElement = false
        NSLayoutConstraint.activate([
            circle.widthAnchor.constraint(equalToConstant: 64),
            circle.heightAnchor.constraint(equalToConstant: 64),
            circle.topAnchor.constraint(equalTo: holder.topAnchor),
            circle.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            circle.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
            image.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
            image.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
        ])
        return holder
    }

    private func heading(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        let descriptor = UIFont.preferredFont(forTextStyle: .title2).fontDescriptor
        label.font = UIFont(descriptor: descriptor.withSymbolicTraits(.traitBold) ?? descriptor, size: 0)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.accessibilityTraits = .header
        label.accessibilityIdentifier = "removeLocalMusic.heading"
        return label
    }

    private func label(
        _ text: String, style: UIFont.TextStyle, color: UIColor = .flaccyLabel, centered: Bool = false, identifier: String? = nil
    ) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = 0
        label.textAlignment = centered ? .center : .natural
        label.accessibilityIdentifier = identifier
        return label
    }

    private func filledButton(_ title: String, tint: UIColor? = nil, identifier: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.filled()
        configuration.title = title
        configuration.cornerStyle = .large
        configuration.buttonSize = .large
        if let tint { configuration.baseBackgroundColor = tint }
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.accessibilityIdentifier = identifier
        button.titleLabel?.numberOfLines = 0
        return button
    }

    private func plainButton(_ title: String, identifier: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.buttonSize = .large
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.accessibilityIdentifier = identifier
        return button
    }
}
