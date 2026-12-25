import AppKit
import FlaccyCore

/// Asks, on the main window, whether a device that wants to join this person's Flaccy Server may.
@MainActor
final class MacServerJoinAlert {

    private let window: () -> NSWindow?
    private var alert: NSAlert?
    private var opening: Task<Void, Never>?

    /// `window` is where the question stands; asked for again each time, since the main window may have been closed.
    init(window: @escaping () -> NSWindow?) {
        self.window = window
    }

    func start() {
        ServerJoinRequests.shared.onQuestion = { [weak self] device in self?.show(device) }
    }

    private func show(_ device: ServerWaitingDevice?) {
        opening?.cancel()
        withdraw()
        guard let device else { return }
        NSApp.requestUserAttention(.informationalRequest)
        opening = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if let window = self.freeWindow { return self.ask(device, on: window) }
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
    }

    /// The main window, once no other sheet is on it. A question waits for a closed window to come back.
    private var freeWindow: NSWindow? {
        guard let window = window(), window.isVisible, window.attachedSheet == nil else { return nil }
        return window
    }

    private func ask(_ device: ServerWaitingDevice, on window: NSWindow) {
        let server = ServerSyncService.engine.connectedServer?.name ?? String(localized: "Flaccy Server")
        let alert = NSAlert()
        alert.messageText = ServerJoinCopy.title(device)
        alert.informativeText = ServerJoinCopy.body(device, server: server)
        alert.addButton(withTitle: ServerJoinCopy.allow)
        alert.addButton(withTitle: ServerJoinCopy.deny).keyEquivalent = "\u{1b}"
        self.alert = alert
        alert.beginSheetModal(for: window) { [weak self] response in
            self?.alert = nil
            switch response {
            case .alertFirstButtonReturn: self?.answer(device, allow: true)
            case .alertSecondButtonReturn: self?.answer(device, allow: false)
            default: break
            }
        }
    }

    /// Takes the question off the window, unanswered, once the device has stopped waiting.
    private func withdraw() {
        guard let sheet = alert?.window, let parent = sheet.sheetParent else { return }
        parent.endSheet(sheet, returnCode: .abort)
    }

    private func answer(_ device: ServerWaitingDevice, allow: Bool) {
        Task { [weak self] in
            do {
                try await ServerJoinRequests.shared.answer(device, allow: allow)
                if allow { MacToast.show(ServerJoinCopy.allowed(device), style: .success, in: self?.window()) }
            } catch {
                ServerJoinRequests.shared.dismiss(device)
                MacToast.show(ServerJoinCopy.failed, style: .error, in: self?.window())
            }
        }
    }
}
