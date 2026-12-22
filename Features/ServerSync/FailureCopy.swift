import FlaccyCore
import Foundation

/// One row of the failure table of docs/server/UX.md section 3 as the sheet shows it: the title, the body, and the buttons in
/// the order they appear.
nonisolated struct FailureCopy: Equatable, Sendable {

    enum Action: Equatable, Sendable {
        case tryAgain
        case openTailscale
        case openSettings
        case addAsRegularServer
        case openAppStore
        case dismiss
        case cancel
    }

    struct Button: Equatable, Sendable {
        let title: String
        let action: Action
    }

    let failure: ServerSetupFailure
    let title: String
    let body: String
    let buttons: [Button]

    init(_ failure: ServerSetupFailure) {
        self.failure = failure
        switch failure {
        case .unreachable(let server):
            title = String(localized: "Can't reach \(server)")
            body = String(localized: "Check that \(server) is on and on the same Wi-Fi as this device, or that Tailscale is on for both. Then try again.")
            buttons = [Button(title: Self.tryAgain, action: .tryAgain), Button(title: Self.openTailscale, action: .openTailscale)]
        case .localNetworkOff(let server):
            title = String(localized: "Local Network is off for Flaccy")
            body = String(localized: "Flaccy needs it to reach \(server) over your Wi-Fi. Turn it on in Settings, then try again.")
            buttons = [Button(title: String(localized: "Open Settings"), action: .openSettings), Button(title: Self.tryAgain, action: .tryAgain)]
        case .nameNotFound(let server):
            title = String(localized: "Can't find \(server)")
            body = String(localized: "Check the address shown on \(server), or scan its code again.")
            buttons = [Button(title: Self.tryAgain, action: .tryAgain)]
        case .codeRefused(let server):
            title = String(localized: "That code didn't work")
            body = String(localized: "A code works once and lasts 10 minutes. Make a new one on \(server) and try again.")
            buttons = [Button(title: Self.tryAgain, action: .tryAgain)]
        case .tooManyTries:
            title = String(localized: "Too many tries")
            body = String(localized: "Wait a minute, then try again.")
            buttons = [Button(title: Self.ok, action: .dismiss)]
        case .notAFlaccyServer(let server):
            title = String(localized: "\(server) isn't a Flaccy Server")
            body = String(localized: "It answered, but not as Flaccy Server. If it is Navidrome or another Subsonic server, add it as a regular server.")
            buttons = [
                Button(title: String(localized: "Add as regular server"), action: .addAsRegularServer),
                Button(title: String(localized: "Cancel"), action: .cancel),
            ]
        case .serverTooOld:
            title = String(localized: "Update your Flaccy Server")
            body = String(localized: "This version of Flaccy needs Flaccy Server 1.0 or newer. Update Flaccy on the Mac that shares, or the flaccy-server package on the computer that runs it.")
            buttons = [Button(title: Self.ok, action: .dismiss)]
        case .appTooOld(let server):
            title = String(localized: "Update Flaccy")
            body = String(localized: "\(server) needs a newer Flaccy than this one.")
            buttons = [Button(title: String(localized: "Open App Store"), action: .openAppStore)]
        case .serverClockWrong(let server):
            title = String(localized: "The clock on \(server) is wrong")
            body = String(localized: "Sync stays off until the date and time on \(server) are right.")
            buttons = [Button(title: Self.ok, action: .dismiss)]
        case .keyChanged(let server):
            title = String(localized: "\(server) has a new security key")
            body = String(localized: "It doesn't match the key from when this device was added, so nothing was sent. If \(server) was reinstalled or moved, remove it and add it again with a new code.")
            buttons = [Button(title: Self.ok, action: .dismiss)]
        case .other(let server):
            title = String(localized: "Couldn't connect to \(server)")
            body = String(localized: "Something unexpected went wrong. Try again, and if it keeps happening, check that \(server) is running Flaccy Server.")
            buttons = [Button(title: Self.tryAgain, action: .tryAgain)]
        }
    }

    private static var tryAgain: String { String(localized: "Try again") }
    private static var openTailscale: String { String(localized: "Open Tailscale") }
    private static var ok: String { String(localized: "OK") }
}
