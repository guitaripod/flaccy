import AppKit
import MidgarCore
import UniformTypeIdentifiers

/// The chart share composer on the Mac, as a sheet over the Recap: the card as it will be sent on the left, and what
/// it shows, the period, the shape and the theme on the right, with Share, Copy Image, Save PNG and Copy Link. Cards
/// come from the same `ChartShareSession` and `ChartCardRenderer` as on iPhone and iPad, so a card made on either is
/// the same picture.
final class ChartShareSheetController: NSViewController {

    private let session: ChartShareSession
    private var period: ChartPeriod
    private var kind: ChartShareKind
    private var themeIndex = 0
    private var themes: [StoryTheme] = []
    private var data: RecapData?
    private var showGeneration = 0

    private let preview = NSImageView()
    private let spinner = NSProgressIndicator()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private let kindControl = NSSegmentedControl()
    private let periodControl = NSSegmentedControl()
    private let formatControl = NSSegmentedControl(
        labels: [String(localized: "Story 9:16"), String(localized: "Post 4:5")], trackingMode: .selectOne, target: nil, action: nil
    )
    private let swatchRow = NSStackView()
    private let linkCheckbox = NSButton(checkboxWithTitle: String(localized: "Add a link to the chart's page"), target: nil, action: nil)
    private let shareButton = NSButton(title: String(localized: "Share…"), target: nil, action: nil)
    private let copyButton = NSButton(title: String(localized: "Copy Image"), target: nil, action: nil)
    private let saveButton = NSButton(title: String(localized: "Save PNG…"), target: nil, action: nil)
    private let linkButton = NSButton(title: String(localized: "Copy Link"), target: nil, action: nil)

    private static let includeLinkKey = "chartShare.includeLink"
    private static let size = NSSize(width: 820, height: 640)
    private static let previewMargin: CGFloat = 24
    private static let controlsMargin: CGFloat = 28

    /// What is left for the controls beside the card.
    private static var controlsWidth: CGFloat {
        let card = (size.height - 2 * previewMargin) * 9 / 16
        return size.width - previewMargin - card - 2 * controlsMargin
    }

    private var format: StoryFormat {
        formatControl.selectedSegment == 1 ? .post : .story
    }

    private var request: ChartShareRequest {
        ChartShareRequest(period: period, kind: kind, format: format, themeIndex: themeIndex)
    }

    init(viewModel: ChartsViewModel, period: ChartPeriod, kind: ChartShareKind = .artists) {
        session = ChartShareSession(viewModel: viewModel)
        self.period = period
        self.kind = kind
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView(frame: NSRect(origin: .zero, size: Self.size))

        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.wantsLayer = true
        preview.layer?.cornerRadius = 14
        preview.layer?.masksToBounds = true
        preview.setAccessibilityRole(.image)
        preview.translatesAutoresizingMaskIntoConstraints = false

        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.alignment = .center
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        let controls = buildControls()
        controls.translatesAutoresizingMaskIntoConstraints = false

        [preview, spinner, emptyLabel, controls].forEach(root.addSubview)
        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: Self.size.width),
            root.heightAnchor.constraint(equalToConstant: Self.size.height),
            preview.topAnchor.constraint(equalTo: root.topAnchor, constant: Self.previewMargin),
            preview.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -Self.previewMargin),
            preview.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.previewMargin),
            preview.widthAnchor.constraint(equalTo: preview.heightAnchor, multiplier: 9.0 / 16.0),
            spinner.centerXAnchor.constraint(equalTo: preview.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: preview.centerYAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: preview.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: preview.leadingAnchor, constant: 20),
            emptyLabel.trailingAnchor.constraint(equalTo: preview.trailingAnchor, constant: -20),
            controls.topAnchor.constraint(equalTo: root.topAnchor, constant: 28),
            controls.leadingAnchor.constraint(equalTo: preview.trailingAnchor, constant: Self.controlsMargin),
            controls.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Self.controlsMargin),
            controls.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -24),
        ])
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        show()
    }

    private func buildControls() -> NSStackView {
        let title = NSTextField(labelWithString: String(localized: "Share Your Chart"))
        title.font = .systemFont(ofSize: 22, weight: .heavy)

        kindControl.segmentCount = ChartShareKind.allCases.count
        for (index, option) in ChartShareKind.allCases.enumerated() {
            kindControl.setLabel(option.displayName, forSegment: index)
            kindControl.setImage(NSImage(systemSymbolName: option.symbol, accessibilityDescription: nil), forSegment: index)
            kindControl.setImageScaling(.scaleProportionallyDown, forSegment: index)
        }
        kindControl.fitWords(in: Self.controlsWidth)
        kindControl.trackingMode = .selectOne
        kindControl.selectedSegment = ChartShareKind.allCases.firstIndex(of: kind) ?? 0
        kindControl.target = self
        kindControl.action = #selector(kindChanged)

        periodControl.segmentCount = ChartPeriod.allCases.count
        for (index, option) in ChartPeriod.allCases.enumerated() {
            periodControl.setLabel(option.shortName, forSegment: index)
            periodControl.setToolTip(option.shareTitle, forSegment: index)
        }
        periodControl.trackingMode = .selectOne
        periodControl.selectedSegment = ChartPeriod.allCases.firstIndex(of: period) ?? 0
        periodControl.target = self
        periodControl.action = #selector(periodChanged)

        formatControl.selectedSegment = 0
        formatControl.target = self
        formatControl.action = #selector(formatChanged)

        swatchRow.orientation = .horizontal
        swatchRow.spacing = 8

        linkCheckbox.state = (UserDefaults.standard.object(forKey: Self.includeLinkKey) as? Bool ?? true) ? .on : .off
        linkCheckbox.target = self
        linkCheckbox.action = #selector(linkToggled)

        for (button, action) in [
            (shareButton, #selector(shareTapped)), (copyButton, #selector(copyTapped)),
            (saveButton, #selector(saveTapped)), (linkButton, #selector(copyLinkTapped)),
        ] {
            button.bezelStyle = .rounded
            button.target = self
            button.action = action
        }
        shareButton.keyEquivalent = "\r"
        shareButton.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
        shareButton.imagePosition = .imageLeading
        let done = NSButton(title: String(localized: "Done"), target: self, action: #selector(doneTapped))
        done.bezelStyle = .rounded
        done.keyEquivalent = "\u{1b}"

        let primary = NSStackView(views: [shareButton, copyButton, saveButton])
        primary.spacing = 8
        let secondary = NSStackView(views: [linkButton, NSView(), done])
        secondary.spacing = 8

        let stack = NSStackView(views: [
            title,
            labeled(String(localized: "Show"), kindControl),
            labeled(String(localized: "Period"), periodControl),
            labeled(String(localized: "Shape"), formatControl),
            labeled(String(localized: "Theme"), swatchRow),
            linkCheckbox,
            primary,
            secondary,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.setCustomSpacing(22, after: title)
        stack.setCustomSpacing(24, after: linkCheckbox)
        secondary.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    private func labeled(_ caption: String, _ content: NSView) -> NSView {
        let label = NSTextField(labelWithString: caption.localizedUppercase)
        label.font = .systemFont(ofSize: 10, weight: .bold)
        label.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [label, content])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        return stack
    }

    /// Shows the card for the current choices: at once when it was drawn before, otherwise once the session has drawn
    /// it. A later choice wins over a card still being drawn for an earlier one.
    private func show() {
        showGeneration += 1
        let generation = showGeneration
        let wanted = request
        preview.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.05).cgColor
        if let ready = session.cachedCard(for: wanted), let data, data.period == period {
            present(ready, data: data)
            session.prefetch(around: wanted)
            return
        }
        spinner.startAnimation(nil)
        Task { [weak self] in
            guard let self else { return }
            let data = await session.data(for: wanted.period)
            let themes = await session.themes(for: wanted.period)
            guard generation == showGeneration else { return }
            self.data = data
            self.themes = themes
            rebuildSwatches()
            guard wanted.kind.hasContent(in: data), let image = await session.card(for: wanted) else {
                guard generation == showGeneration else { return }
                showEmpty(for: data)
                return
            }
            guard generation == showGeneration else { return }
            present(image, data: data)
            session.prefetch(around: wanted)
        }
    }

    private func present(_ image: NSImage, data: RecapData) {
        spinner.stopAnimation(nil)
        emptyLabel.isHidden = true
        preview.image = image
        if linkCheckbox.state == .on, let long = ChartShareText.link(kind: kind, data: data) {
            Task { _ = await ChartShortLinks.shared.url(for: long) }
        }
        preview.setAccessibilityLabel(ChartShareText.caption(kind: kind, data: data))
        setActionsEnabled(true)
    }

    private func showEmpty(for data: RecapData) {
        spinner.stopAnimation(nil)
        preview.image = nil
        emptyLabel.stringValue = data.hasContent
            ? String(localized: "\(data.period.shareTitle) \u{00B7} \(kind.displayName): nothing to show. Try a longer period.")
            : String(localized: "\(data.period.shareTitle): no plays yet. Play some music, or pick a longer period.")
        emptyLabel.isHidden = false
        setActionsEnabled(false)
    }

    private func setActionsEnabled(_ enabled: Bool) {
        [shareButton, copyButton, saveButton, linkButton].forEach { $0.isEnabled = enabled }
    }

    private func rebuildSwatches() {
        swatchRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        themeIndex = min(themeIndex, max(themes.count - 1, 0))
        for (index, theme) in themes.enumerated() {
            let swatch = NSButton(title: "", target: self, action: #selector(themeChanged(_:)))
            swatch.isBordered = false
            swatch.wantsLayer = true
            swatch.tag = index
            swatch.layer?.backgroundColor = theme.accent.cgColor
            swatch.layer?.cornerRadius = 11
            swatch.layer?.borderColor = NSColor.labelColor.cgColor
            swatch.layer?.borderWidth = index == themeIndex ? 2.5 : 0
            swatch.toolTip = theme.name
            swatch.setAccessibilityLabel(theme.name)
            NSLayoutConstraint.activate([
                swatch.widthAnchor.constraint(equalToConstant: 22),
                swatch.heightAnchor.constraint(equalToConstant: 22),
            ])
            swatchRow.addArrangedSubview(swatch)
        }
    }

    @objc private func kindChanged() {
        let kinds = ChartShareKind.allCases
        guard kinds.indices.contains(kindControl.selectedSegment) else { return }
        kind = kinds[kindControl.selectedSegment]
        show()
    }

    @objc private func periodChanged() {
        let periods = ChartPeriod.allCases
        guard periods.indices.contains(periodControl.selectedSegment) else { return }
        period = periods[periodControl.selectedSegment]
        show()
    }

    @objc private func formatChanged() {
        show()
    }

    @objc private func themeChanged(_ sender: NSButton) {
        themeIndex = sender.tag
        for case let swatch as NSButton in swatchRow.arrangedSubviews {
            swatch.layer?.borderWidth = swatch.tag == themeIndex ? 2.5 : 0
        }
        show()
    }

    @objc private func linkToggled() {
        UserDefaults.standard.set(linkCheckbox.state == .on, forKey: Self.includeLinkKey)
    }

    @objc private func doneTapped() {
        dismiss(nil)
    }

    private var currentCard: NSImage? {
        session.cachedCard(for: request) ?? preview.image
    }

    private var currentLink: URL? {
        data.flatMap { ChartShareText.link(kind: kind, data: $0) }
    }

    /// The card as a PNG file under a readable name, so the sharing services receive the lossless picture.
    private func cardFile() -> URL? {
        guard let png = currentCard?.pngData() else { return nil }
        let folder = DiskCaches.sharedFiles.url
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(ChartShareText.fileName(kind: kind, period: period))
        do {
            try png.write(to: url, options: .atomic)
            return url
        } catch {
            MidgarLog.error("A chart card was not written for sharing: \(error.localizedDescription)", category: .ui)
            return nil
        }
    }

    @objc private func shareTapped() {
        guard let file = cardFile() else {
            MacToast.show(String(localized: "Couldn't prepare the card — it couldn't be written to disk. Check free space, then try again."), style: .error, in: view.window)
            return
        }
        let long = linkCheckbox.state == .on ? currentLink : nil
        Task { [weak self] in
            var items: [Any] = [file]
            if let long { items.append(await ChartShortLinks.shared.url(for: long)) }
            guard let self else { return }
            let picker = NSSharingServicePicker(items: items)
            picker.show(relativeTo: shareButton.bounds, of: shareButton, preferredEdge: .minY)
            MidgarLog.info("Chart card share opened: \(kind.rawValue) \(period.rawValue)", category: .ui)
        }
    }

    @objc private func copyTapped() {
        guard let image = currentCard else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        MacToast.show(String(localized: "Card copied"), style: .success, in: view.window)
    }

    @objc private func copyLinkTapped() {
        guard let long = currentLink else { return }
        Task { [weak self] in
            let link = await ChartShortLinks.shared.url(for: long)
            guard let self else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link.absoluteString, forType: .string)
            MacToast.show(String(localized: "Link copied"), style: .success, in: view.window)
        }
    }

    @objc private func saveTapped() {
        guard let png = currentCard?.pngData(), let window = view.window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = ChartShareText.fileName(kind: kind, period: period)
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try png.write(to: url, options: .atomic)
                MacToast.show(String(localized: "Saved \(url.lastPathComponent)"), style: .success, in: self?.view.window)
            } catch {
                MacToast.show(
                    String(localized: "Couldn't save \u{201C}\(url.lastPathComponent)\u{201D} — \(error.localizedDescription) Pick another folder and try again."),
                    style: .error, in: self?.view.window
                )
            }
        }
    }
}
