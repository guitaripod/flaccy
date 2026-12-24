import AppKit
import FlaccyCore
import UniformTypeIdentifiers

/// The Mac's import sheet: paste or open an Equalizer APO or AutoEq profile,
/// see the curve it makes, and add it. The same text the iPhone and Linux read.
final class MacEqualizerImportViewController: NSViewController, NSTextViewDelegate {

    var onFinish: (() -> Void)?

    private let engine = EqualizerEngine.shared
    private let accent: NSColor
    private let initialText: String
    private let textView = MacProfileTextView()
    /// Where a profile comes from while there is none, and why a text gives none.
    private let noteLabel = NSTextField(wrappingLabelWithString: "")
    private let detectedLabel = NSTextField(labelWithString: "")
    private let warningLabel = NSTextField(wrappingLabelWithString: "")
    private let nameField = NSTextField()
    private let preview = MacCurveThumbnailView()
    private let addButton = NSButton()
    private let useButton = NSButton()
    private var parsed: EqualizerProfileText.Parsed?

    init(accent: NSColor, initialText: String = "") {
        self.accent = accent
        self.initialText = initialText
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let root = NSView()
        view = root

        let title = NSTextField(labelWithString: String(localized: "Import a Profile"))
        title.font = .systemFont(ofSize: 17, weight: .bold)

        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: 4, height: 8)
        textView.autoresizingMask = [.width]
        textView.placeholder = String(localized: "Paste an Equalizer APO or AutoEq profile here, or use the buttons below.")
        textView.setAccessibilityLabel(String(localized: "Profile text"))
        textView.string = initialText
        textView.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 150).isActive = true

        let paste = NSButton(title: String(localized: "Paste"), target: self, action: #selector(pasteText))
        let file = NSButton(title: String(localized: "Choose File…"), target: self, action: #selector(chooseFile))
        let site = NSButton(title: "autoeq.app", target: self, action: #selector(openSite))
        let sources = NSStackView(views: [paste, file, site])
        sources.spacing = 8
        noteLabel.font = .systemFont(ofSize: 12)
        noteLabel.textColor = .secondaryLabelColor

        detectedLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        detectedLabel.textColor = MacColors.lossless
        warningLabel.font = .systemFont(ofSize: 12)
        warningLabel.textColor = EqualizerTheme.caution
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.heightAnchor.constraint(equalToConstant: 84).isActive = true
        nameField.placeholderString = String(localized: "Name")
        nameField.writeFromTheLeadingEdge()

        addButton.title = String(localized: "Add to Presets")
        addButton.target = self
        addButton.action = #selector(addOnly)
        useButton.title = String(localized: "Add and Use")
        useButton.bezelStyle = .rounded
        useButton.keyEquivalent = "\r"
        useButton.target = self
        useButton.action = #selector(addAndUse)
        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [NSView(), cancel, addButton, useButton])
        buttons.spacing = 8

        let column = NSStackView(views: [title, scroll, sources, noteLabel, detectedLabel, preview, warningLabel, nameField, buttons])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 12
        column.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(column)
        let narrow = root.widthAnchor.constraint(equalToConstant: 520)
        narrow.priority = .windowSizeStayPut + 5
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            column.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
            column.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            column.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            scroll.widthAnchor.constraint(equalTo: column.widthAnchor),
            noteLabel.widthAnchor.constraint(equalTo: column.widthAnchor),
            preview.widthAnchor.constraint(equalTo: column.widthAnchor),
            nameField.widthAnchor.constraint(equalTo: column.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: column.widthAnchor),
            root.widthAnchor.constraint(greaterThanOrEqualToConstant: 520),
            narrow,
        ])
        reparse()
    }

    func textDidChange(_ notification: Notification) {
        reparse()
    }

    private func reparse() {
        parsed = EqualizerProfileText.parse(textView.string, fallbackName: String(localized: "Imported profile"))
        let hasProfile = parsed != nil
        for view in [detectedLabel, preview, nameField, addButton, useButton] { view.isHidden = !hasProfile }
        noteLabel.isHidden = hasProfile
        guard let parsed else {
            warningLabel.isHidden = true
            if textView.string.isEmpty {
                say(String(localized: "AutoEq publishes corrections for hundreds of headphones. Copy a ParametricEQ.txt from autoeq.app, come back, and paste it here."), isProblem: false)
            } else {
                say(String(localized: "That isn’t a profile Flaccy can read. It understands Equalizer APO and AutoEq text."), isProblem: true)
            }
            return
        }
        let filters = parsed.profile.kind == .graphic ? GraphicSolver.centres.count : parsed.profile.bands.count
        detectedLabel.stringValue = String(localized: "Profile detected · \(filters) filters").dotsKept
        warningLabel.isHidden = parsed.droppedFilters == 0
        warningLabel.stringValue = String(localized: "\(parsed.droppedFilters) filters could not be kept: a profile holds up to 10, and Flaccy kept the strongest.")
        if nameField.stringValue.isEmpty { nameField.stringValue = parsed.profile.name }
        preview.set(bands: parsed.profile.resolvedBands(), accent: accent, isEnabled: true)
    }

    /// Writes under the buttons what to do next, or why the text, the clipboard or the file gave no profile.
    private func say(_ text: String, isProblem: Bool) {
        noteLabel.stringValue = text
        noteLabel.textColor = isProblem ? EqualizerTheme.caution : .secondaryLabelColor
        noteLabel.isHidden = false
        guard isProblem, let window = view.window else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
    }

    @objc private func pasteText() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            say(String(localized: "The clipboard has no text"), isProblem: true)
            return
        }
        textView.string = text
        reparse()
    }

    @objc private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .text]
        panel.allowsMultipleSelection = false
        guard let window = view.window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.read(url)
        }
    }

    private func read(_ file: URL) {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else {
            say(String(localized: "Couldn't read that file as UTF-8 text. Equalizer APO and AutoEq profiles are plain text files."), isProblem: true)
            return
        }
        textView.string = text
        nameField.stringValue = file.deletingPathExtension().lastPathComponent
        reparse()
    }

    @objc private func openSite() {
        if let url = URL(string: "https://autoeq.app") { NSWorkspace.shared.open(url) }
    }

    @objc private func addOnly() {
        commit(use: false)
    }

    @objc private func addAndUse() {
        commit(use: true)
    }

    @objc private func cancel() {
        dismiss(nil)
    }

    private func commit(use: Bool) {
        guard let parsed else { return }
        var name = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { name = parsed.profile.name }
        let outcome = engine.importProfile(text: textView.string, name: name, use: use)
        guard case .imported(let profile, _) = outcome else { return }
        if profile.name != name { engine.rename(profileID: profile.id, to: name) }
        onFinish?()
        dismiss(nil)
    }
}

/// A text view that says what belongs in it for as long as it is empty.
private final class MacProfileTextView: NSTextView {

    var placeholder = ""

    override var string: String {
        didSet { needsDisplay = true }
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, let container = textContainer else { return }
        let room = NSRect(origin: textContainerOrigin, size: container.size).insetBy(dx: container.lineFragmentPadding, dy: 0)
        (placeholder as NSString).draw(
            with: NSRect(x: room.minX, y: room.minY, width: room.width, height: bounds.height - room.minY),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.placeholderTextColor]
        )
    }
}
