import FlaccyCore
import Foundation

/// Every sentence Play On shows, on iPhone, iPad and Mac.
enum PlayOnCopy {

    static var title: String { String(localized: "Play On") }
    static var prompt: String { String(localized: "Choose where your music plays.") }
    static var sendTitle: String { String(localized: "Send Music To") }
    static var throwHint: String { String(localized: "Tap a device, or throw the cover at it.") }
    static var startTitle: String { String(localized: "Play Music On") }
    static var startHint: String { String(localized: "Choose a device, then pick something to play.") }
    static var elsewhereTitle: String { String(localized: "On Your Other Devices") }
    static var elsewhereHint: String {
        String(localized: "Control leaves the music where it is. Play Here moves it to this device.")
    }
    static var stopControlling: String { String(localized: "Stop Controlling") }
    static var controlAction: String { String(localized: "Control Without Moving") }
    static var playHere: String { String(localized: "Play Here") }
    static var control: String { String(localized: "Control") }
    static var notNow: String { String(localized: "Not Now") }
    static var volume: String { String(localized: "Volume") }
    static var airPlayRow: String { String(localized: "AirPlay & Bluetooth") }
    static var emptyTitle: String { String(localized: "No other devices are online") }
    static var setupTitle: String { String(localized: "Play your music on any of your devices") }
    static var setupBody: String {
        String(localized: "Play On moves what’s playing between your iPhone, iPad, Mac and Linux computer, and works every control from any of them. It runs through your own Flaccy Server.")
    }
    static var setupAction: String { String(localized: "Set Up Flaccy Server") }
    static var proBody: String {
        String(localized: "Play On comes with Flaccy Pro, together with sync between your devices.")
    }
    static var proAction: String { String(localized: "See Flaccy Pro") }
    static var selected: String { String(localized: "Selected") }
    static var buttonHint: String { String(localized: "Shows your other devices and moves the music between them") }

    static func emptyBody(server: String) -> String {
        String(localized: "Open Flaccy on another device connected to \(server), and it shows up here.")
    }

    static func connecting(to server: String) -> String {
        String(localized: "Connecting to \(server)…")
    }

    static func playingOn(_ device: String) -> String {
        String(localized: "Playing on \(device)")
    }

    static func pausedOn(_ device: String) -> String {
        String(localized: "Paused on \(device)")
    }

    /// Where a song is and whether it plays there, nil for this device. This one goes by its name alone, which does not bend to
    /// fit inside a sentence in every language.
    static func place(of device: String?, isPlaying: Bool) -> String {
        guard let device else { return isPlaying ? thisDevice : [thisDevice, String(localized: "Paused")].joinedByDots() }
        return isPlaying ? playingOn(device) : pausedOn(device)
    }

    static func send(to device: String) -> String {
        String(localized: "Send to \(device)")
    }

    static func control(_ device: String) -> String {
        String(localized: "Control \(device)")
    }

    static func playHere(from device: String) -> String {
        String(localized: "Play Here from \(device)")
    }

    static func moving(to device: String) -> String {
        String(localized: "Moving to \(device)…")
    }

    static var thisDevice: String {
        switch PlayOnService.ownKind {
        case .mac: String(localized: "This Mac")
        case .ipad: String(localized: "This iPad")
        case .tv: String(localized: "This Apple TV")
        default: String(localized: "This iPhone")
        }
    }

    static func symbol(for kind: PlayOn.Kind) -> String {
        switch kind {
        case .iphone: "iphone"
        case .ipad: "ipad"
        case .mac: "laptopcomputer"
        case .tv: "appletv"
        case .linux: "pc"
        case .other: "hifispeaker"
        }
    }

    static let controlSymbol = "slider.horizontal.3"
    static let playHereSymbol = "arrow.down.to.line"

    /// The symbol of the Play On button and its strip.
    static let buttonSymbol = "laptopcomputer.and.iphone"
}
