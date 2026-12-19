import AppKit
import FlaccyCore
import MidgarCore

/// The Mac sheet that removes every song stored on this Mac: what goes and how much room it takes, how much of it a server
/// already holds with the move to it a click away, the downloads that can go too, a confirmation, and what it did.
final class RemoveLocalMusicPanelViewController: NSViewController {

    private static let width: CGFloat = 460

    private let content = NSStackView()
    private var includesDownloads = false
    private var observers: [NSObjectProtocol] = []
    private var shownPhase: LocalMusicRemoval.Phase?
    private var isClosing = false

    override func loadView() {
        view = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.setAccessibilityIdentifier("removeLocalMusic.sheet")
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 12
        content.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 20, right: 24)
        content.translatesAutoresizingMaskIntoConstraints = false
        content.setHuggingPriority(.required, for: .vertical)
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.topAnchor),
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            view.widthAnchor.constraint(equalToConstant: Self.width),
        ])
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

    override func viewDidDisappear() {
        super.viewDidDisappear()
        isClosing = true
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        LocalMusicRemoval.shared.reset()
    }

    /// A move to a server, finished from the sheet this one opened, changes what is stored here.
    private func measureAgainIfShowingInventory() {
        guard !isClosing else { return }
        switch LocalMusicRemoval.shared.phase {
        case .ready, .checking: Task { await LocalMusicRemoval.shared.prepare() }
        default: break
        }
    }

    private func render() {
        guard isViewLoaded else { return }
        let phase = LocalMusicRemoval.shared.phase
        guard phase != shownPhase else { return }
        feedback(for: phase)
        shownPhase = phase
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch phase {
        case .idle, .checking:
            add(working(LocalMusicRemovalCopy.checking))
            add(buttons([cancelButton()]))
        case .ready(let inventory) where inventory.isEmpty:
            add(line(LocalMusicRemovalCopy.nothing, id: "removeLocalMusic.message"))
            add(buttons([defaultButton(ServerMoveCopy.done, id: "removeLocalMusic.done") { [weak self] in self?.close() }]))
        case .ready(let inventory):
            renderInventory(inventory)
        case .unavailable(let reason):
            add(line(reason, id: "removeLocalMusic.message"))
            add(buttons([defaultButton(ServerMoveCopy.done, id: "removeLocalMusic.done") { [weak self] in self?.close() }]))
        case .removing:
            add(working(LocalMusicRemovalCopy.removing))
        case .finished(let summary):
            add(heading(LocalMusicRemovalCopy.finishedHeading(summary)))
            for text in LocalMusicRemovalCopy.summaryLines(summary) { add(line(text, id: "removeLocalMusic.summary")) }
            add(buttons([defaultButton(ServerMoveCopy.done, id: "removeLocalMusic.done") { [weak self] in self?.close() }]))
        case .failed(let summary):
            add(heading(LocalMusicRemovalCopy.failedTitle))
            add(line(LocalMusicRemovalCopy.notRemoved(items: summary.failed), id: "removeLocalMusic.failure"))
            if let failure = summary.failure { add(secondary(failure)) }
            add(buttons([
                cancelButton(),
                defaultButton(ServerMoveCopy.tryAgain, id: "removeLocalMusic.tryAgain") {
                    LocalMusicRemoval.shared.reset()
                    Task { await LocalMusicRemoval.shared.prepare() }
                },
            ]))
        }
        fitSheet()
    }

    private func renderInventory(_ inventory: LocalMusicInventory) {
        let downloadsOnly = !inventory.holdsLocalMusic
        add(heading(LocalMusicRemovalCopy.title))
        if downloadsOnly {
            add(line(LocalMusicRemovalCopy.nothing, id: "removeLocalMusic.lead"))
        } else {
            add(line(LocalMusicRemovalCopy.lead(songs: inventory.songs, bytes: inventory.bytes, toTrash: inventory.toTrash), id: "removeLocalMusic.lead"))
            if let cover = inventory.cover {
                add(secondary(LocalMusicRemovalCopy.onServer(songs: cover.songs, server: cover.serverName)))
                let move = PanelButton(title: LocalMusicRemovalCopy.moveFirst(server: cover.serverName)) { [weak self] in
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    self?.presentAsSheet(ServerMovePanelViewController(serverID: cover.serverID))
                }
                move.bezelStyle = .rounded
                move.image = NSImage(systemSymbolName: "server.rack", accessibilityDescription: nil)
                move.imagePosition = .imageLeading
                move.setAccessibilityIdentifier("removeLocalMusic.moveFirst")
                add(buttons([move], leading: true))
                if cover.onlyHere > 0 { add(warning(LocalMusicRemovalCopy.onlyHere(songs: cover.onlyHere))) }
            } else {
                add(warning(LocalMusicRemovalCopy.noServer))
            }
        }
        if inventory.downloadSongs > 0 {
            let check = PanelButton(title: LocalMusicRemovalCopy.downloadsTitle) { [weak self] in
                guard let self else { return }
                self.includesDownloads.toggle()
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            check.setButtonType(.switch)
            check.state = downloadsOnly || includesDownloads ? .on : .off
            check.isEnabled = !downloadsOnly
            check.setAccessibilityIdentifier("removeLocalMusic.downloads")
            let detail = secondary(LocalMusicRemovalCopy.downloadsDetail(songs: inventory.downloadSongs, bytes: inventory.downloadBytes))
            let stack = NSStackView(views: [check, detail])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 2
            detail.translatesAutoresizingMaskIntoConstraints = false
            detail.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 20).isActive = true
            detail.trailingAnchor.constraint(equalTo: stack.trailingAnchor).isActive = true
            add(stack)
        }
        add(secondary(LocalMusicRemovalCopy.stays))
        let title = downloadsOnly ? LocalMusicRemovalCopy.removeDownloadsButton : LocalMusicRemovalCopy.removeButton(songs: inventory.songs)
        let remove = PanelButton(title: title) { [weak self] in
            guard let self else { return }
            self.confirm(inventory, includingDownloads: downloadsOnly || self.includesDownloads)
        }
        remove.bezelStyle = .rounded
        remove.hasDestructiveAction = true
        remove.bezelColor = .systemRed
        remove.keyEquivalent = "\r"
        remove.setAccessibilityIdentifier("removeLocalMusic.remove")
        add(buttons([cancelButton(), remove]))
    }

    /// Asks once more with the system's critical alert, the way Finder asks before emptying the Trash.
    private func confirm(_ inventory: LocalMusicInventory, includingDownloads: Bool) {
        guard let window = view.window else { return }
        let downloadsOnly = !inventory.holdsLocalMusic
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = downloadsOnly ? LocalMusicRemovalCopy.removeDownloadsButton : LocalMusicRemovalCopy.confirmTitle(songs: inventory.songs)
        alert.informativeText = LocalMusicRemovalCopy.confirmMessage(toTrash: inventory.toTrash && !downloadsOnly)
        let remove = alert.addButton(withTitle: LocalMusicRemovalCopy.confirmAction)
        remove.hasDestructiveAction = true
        remove.keyEquivalent = ""
        let cancel = alert.addButton(withTitle: LocalMusicRemovalCopy.cancel)
        cancel.keyEquivalent = "\r"
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            Task { await LocalMusicRemoval.shared.start(inventory, includingDownloads: includingDownloads) }
        }
    }

    /// The sheet is as tall as what it says, so the result does not sit in the inventory's height.
    private func fitSheet() {
        content.layoutSubtreeIfNeeded()
        let size = NSSize(width: Self.width, height: content.fittingSize.height)
        preferredContentSize = size
        guard let window = view.window, window.contentRect(forFrameRect: window.frame).size != size else { return }
        window.setContentSize(size)
    }

    private func feedback(for phase: LocalMusicRemoval.Phase) {
        switch phase {
        case .finished, .failed: NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        default: break
        }
    }

    private func close() {
        guard !LocalMusicRemoval.shared.isRemoving else { return }
        isClosing = true
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        dismiss(nil)
    }

    private func add(_ view: NSView) {
        content.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -48).isActive = true
    }

    private func working(_ text: String) -> NSView {
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        let row = NSStackView(views: [spinner, secondary(text)])
        row.orientation = .horizontal
        row.setAccessibilityIdentifier("removeLocalMusic.working")
        return row
    }

    private func heading(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.setAccessibilityIdentifier("removeLocalMusic.heading")
        return label
    }

    private func line(_ text: String, id: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 13)
        label.setAccessibilityIdentifier(id)
        return label
    }

    private func secondary(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        return label
    }

    private func warning(_ text: String) -> NSView {
        let icon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .systemOrange
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        let label = line(text, id: "removeLocalMusic.warning")
        let row = NSStackView(views: [icon, label])
        row.orientation = .horizontal
        row.alignment = .firstBaseline
        row.spacing = 6
        return row
    }

    private func buttons(_ items: [NSButton], leading: Bool = false) -> NSView {
        let row = NSStackView(views: leading ? items + [NSView()] : [NSView()] + items)
        row.orientation = .horizontal
        return row
    }

    private func defaultButton(_ title: String, id: String, action: @escaping () -> Void) -> NSButton {
        let button = PanelButton(title: title, action: action)
        button.bezelStyle = .rounded
        button.keyEquivalent = "\r"
        button.setAccessibilityIdentifier(id)
        return button
    }

    private func cancelButton() -> NSButton {
        let button = PanelButton(title: LocalMusicRemovalCopy.cancel) { [weak self] in self?.close() }
        button.bezelStyle = .rounded
        button.keyEquivalent = "\u{1b}"
        button.setAccessibilityIdentifier("removeLocalMusic.cancel")
        return button
    }
}
