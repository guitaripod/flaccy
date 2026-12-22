import Foundation

/// The words of the Flaccy Server guide, per computer that can run the server: what starts it, what it prints,
/// and the command that prints another code.
nonisolated enum ServerSetupCopy {

    enum Platform: Int, CaseIterable {
        case mac
        case windows
        case linux
        case nas

        var title: String {
            switch self {
            case .mac: String(localized: "Mac")
            case .windows: String(localized: "Windows")
            case .linux: String(localized: "Linux")
            case .nas: String(localized: "NAS")
            }
        }

        var stepOneDetail: String {
            switch self {
            case .mac:
                String(localized: "Open Flaccy on the Mac, choose Settings › Servers and turn on Share this Mac's library. Nothing to install.")
            case .windows:
                String(localized: "On the PC that stays on, open PowerShell from the Start menu and run this line. It installs Flaccy Server, finds your music and starts by itself whenever you sign in.")
            case .linux:
                String(localized: "On the computer that stays on, install Flaccy Server from the full guide, then run setup. It finds your music, scans it and keeps running after you log out.")
            case .nas:
                String(localized: "On a NAS, run the Docker Compose file from the Flaccy Server release. It ships with a Tailscale sidecar, so the server is reachable from anywhere.")
            }
        }

        var stepOneCommand: String? {
            switch self {
            case .mac: nil
            case .windows: "irm https://midgarcorp.cc/flaccy/server.ps1 | iex"
            case .linux: "flaccy-server setup"
            case .nas: "docker compose up -d"
            }
        }

        var stepTwoDetail: String {
            switch self {
            case .mac:
                String(localized: "The Mac shows a code the moment sharing is on. Press Add a Device… for a fresh one that lets in one iPhone or iPad.")
            case .windows:
                String(localized: "Setup shows a QR code and a flaccy:// link. For another device, open Flaccy Server in the Start menu: it shows a new code.")
            case .linux:
                String(localized: "Setup prints a QR code and a flaccy:// link. Another device gets in with a new code from:")
            case .nas:
                String(localized: "The server prints a QR code on the address it starts on. Another device gets in with a new code from:")
            }
        }

        var stepTwoCommand: String? {
            switch self {
            case .mac, .windows: nil
            case .linux, .nas: "flaccy-server enroll"
            }
        }
    }

    static var platformCaption: String { String(localized: "Which computer runs it?") }
    static var stepTwoTitle: String { String(localized: "Get a code") }
    static var computerLabel: String { String(localized: "Your computer") }
    static var deviceLabel: String { DeviceKind.isPad ? String(localized: "This iPad") : String(localized: "This iPhone") }
    static var networkLabel: String { String(localized: "Same Wi-Fi") }
    static var diagramDescription: String {
        String(localized: "Your computer and \(deviceLabel) over the same Wi-Fi.")
    }
    static var fullGuide: String { String(localized: "Open the Full Guide") }
}
