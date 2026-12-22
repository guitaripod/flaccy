import AppKit
import FlaccyCore

/// Transient glass pill dropped in from the top of the window, mirroring the
/// iOS ToastView language: SF Symbol + message, auto-dismissed, one at a time.
/// It stays as long as its words take to read, and VoiceOver says them.
@MainActor
enum MacToast {

    enum Style {
        case info
        case success
        case error

        var symbolName: String {
            switch self {
            case .info: "info.circle.fill"
            case .success: "checkmark.circle.fill"
            case .error: "exclamationmark.triangle.fill"
            }
        }

        var tint: NSColor {
            switch self {
            case .info: .secondaryLabelColor
            case .success: .systemGreen
            case .error: .systemRed
            }
        }
    }

    private static var currentToast: NSView?

    /// The import's running count, retitled in place until the shared
    /// sentence reports how it ended.
    static func showImport(in window: NSWindow?) -> Live {
        showLive(ImportOutcomeCopy.scanning, in: window)
    }

    static func show(_ message: String, style: Style = .info, in window: NSWindow?) {
        guard let toast = makeToast(message, style: style, in: window)?.toast else { return }
        present(toast)
        announce(message, in: window)
        dismiss(toast, after: ReadingPace.seconds(for: message))
    }

    private static func announce(_ message: String, in window: NSWindow?) {
        guard let window else { return }
        NSAccessibility.post(
            element: window, notification: .announcementRequested,
            userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue]
        )
    }

    /// A toast that stays long enough to act on and carries one button; pressing
    /// it dismisses the toast and runs `handler`.
    static func showAction(
        _ message: String,
        actionTitle: String,
        style: Style = .info,
        in window: NSWindow?,
        handler: @escaping @MainActor () -> Void
    ) {
        guard let made = makeToast(message, style: style, in: window, action: actionTitle) else { return }
        let toast = made.toast
        made.button?.onPress = { [weak toast] in
            if let toast, toast === currentToast {
                toast.removeFromSuperview()
                currentToast = nil
            }
            handler()
        }
        present(toast)
        announce(message, in: window)
        dismiss(toast, after: 10)
    }

    private static func dismiss(_ toast: NSView, after seconds: Double) {
        Task { [weak toast] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let toast, toast === currentToast else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.3
                toast.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated {
                    toast.removeFromSuperview()
                    if currentToast === toast { currentToast = nil }
                }
            })
        }
    }

    /// A toast that stays up while work runs and is retitled in place — its
    /// digits monospaced so a running count does not jitter the pill — until
    /// `finish` hands over to the ordinary toast that reports the result. Any
    /// other toast shown meanwhile simply replaces it.
    static func showLive(_ message: String, in window: NSWindow?) -> Live {
        let made = makeToast(message, style: .info, in: window)
        if let made {
            made.label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            present(made.toast)
        }
        return Live(toast: made?.toast, label: made?.label, window: window)
    }

    final class Live {
        private weak var toast: NSView?
        private weak var label: NSTextField?
        private weak var window: NSWindow?
        private var isFinished = false

        fileprivate init(toast: NSView?, label: NSTextField?, window: NSWindow?) {
            self.toast = toast
            self.label = label
            self.window = window
        }

        func update(_ message: String) {
            guard !isFinished else { return }
            label?.stringValue = message
        }

        func update(_ progress: LibraryImportProgress) {
            update(ImportOutcomeCopy.progress(progress))
        }

        func finish(reporting outcome: LibraryImportOutcome) {
            let report = ImportOutcomeCopy.report(outcome)
            guard report.isDeadEnd else {
                finish(report.message, style: report.isFailure ? .error : (report.isNoOp ? .info : .success))
                return
            }
            explainDeadEnd(report.message)
        }

        /// A pick that added nothing says why at a length a one-line toast would cut off, in a sheet the person reads
        /// and closes.
        private func explainDeadEnd(_ reason: String) {
            guard !isFinished else { return }
            isFinished = true
            if let toast, toast === MacToast.currentToast {
                toast.removeFromSuperview()
                MacToast.currentToast = nil
            }
            let alert = NSAlert()
            alert.messageText = String(localized: "Nothing Was Added")
            alert.informativeText = reason
            alert.addButton(withTitle: String(localized: "OK"))
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            if let window {
                alert.beginSheetModal(for: window)
            } else {
                alert.runModal()
            }
        }

        func finish(_ message: String, style: Style) {
            guard !isFinished else { return }
            isFinished = true
            if let toast, toast === MacToast.currentToast {
                toast.removeFromSuperview()
                MacToast.currentToast = nil
            }
            MacToast.show(message, style: style, in: window)
        }
    }

    private static func present(_ toast: NSView) {
        currentToast = toast
        toast.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            toast.animator().alphaValue = 1
        }
    }

    private static func makeToast(
        _ message: String, style: Style, in window: NSWindow?, action actionTitle: String? = nil
    ) -> (toast: NSView, label: NSTextField, button: ActionButton?)? {
        guard let contentView = window?.contentView else { return nil }
        currentToast?.removeFromSuperview()

        let icon = NSImageView(image: NSImage(
            systemSymbolName: style.symbolName, accessibilityDescription: nil
        ) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        icon.contentTintColor = style.tint

        let button = actionTitle.map(ActionButton.init(title:))
        let label = NSTextField(wrappingLabelWithString: message)
        label.isSelectable = false
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.preferredMaxLayoutWidth = readableWidth(in: contentView, beside: button)
        label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        let toast = MacLiquidGlass.surface(hosting: row(icon, label, button), cornerRadius: 17)
        toast.translatesAutoresizingMaskIntoConstraints = false
        toast.wantsLayer = true
        toast.layer?.shadowColor = NSColor.black.withAlphaComponent(0.3).cgColor
        toast.layer?.shadowOffset = CGSize(width: 0, height: -4)
        toast.layer?.shadowRadius = 14
        toast.layer?.shadowOpacity = 1

        contentView.addSubview(toast)
        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            toast.topAnchor.constraint(equalTo: contentView.safeAreaLayoutGuide.topAnchor, constant: 12),
            toast.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, constant: -48),
        ])
        return (toast, label, button)
    }

    /// Icon, words and button side by side. A stack view would drop its top and bottom insets around a label of several
    /// lines, so the room above and below the words is held by constraints.
    private static func row(_ icon: NSImageView, _ label: NSTextField, _ button: ActionButton?) -> NSView {
        let row = NSView()
        let views: [NSView] = [icon, label] + (button.map { [$0] } ?? [])
        for view in views {
            view.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(view)
            view.centerYAnchor.constraint(equalTo: row.centerYAnchor).isActive = true
        }
        for (view, next) in zip(views, views.dropFirst()) {
            next.leadingAnchor.constraint(equalTo: view.trailingAnchor, constant: 8).isActive = true
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 16),
            (button ?? label).trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -16),
            label.topAnchor.constraint(equalTo: row.topAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -10),
        ])
        return row
    }

    /// The width a message wraps at: easy to read, and inside the window with the icon, the button and the margins.
    private static func readableWidth(in contentView: NSView, beside button: NSButton?) -> CGFloat {
        let taken = 48 + 32 + 24 + (button.map { $0.fittingSize.width + 8 } ?? 0)
        return min(480, max(160, contentView.bounds.width - taken))
    }

    private final class ActionButton: NSButton {
        var onPress: (@MainActor () -> Void)?

        convenience init(title: String) {
            self.init(title: title, target: nil, action: nil)
            target = self
            action = #selector(pressed)
            isBordered = false
            font = .systemFont(ofSize: 13, weight: .bold)
            contentTintColor = .flaccyLabel
        }

        @objc private func pressed() {
            onPress?()
        }
    }
}
