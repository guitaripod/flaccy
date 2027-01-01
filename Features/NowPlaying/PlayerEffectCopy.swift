import UIKit

/// The words of the player's effects, wherever one is chosen or explained.
enum PlayerEffectCopy {

    static var title: String { String(localized: "Player Effect") }
    static var beta: String { String(localized: "Beta") }
    static var about: String { String(localized: "About the Beta") }

    static func name(_ effect: PlayerEffect?) -> String {
        switch effect {
        case nil: String(localized: "Off")
        case .water: String(localized: "Water")
        }
    }

    static func symbol(_ effect: PlayerEffect?) -> String {
        switch effect {
        case nil: "circle.slash"
        case .water: "water.waves"
        }
    }

    /// What an effect does and costs, or why none shows.
    static var footer: String {
        UIAccessibility.isReduceMotionEnabled
            ? String(localized: "Reduce Motion is on for this device, so the player doesn't move with the music.")
            : String(localized: "An effect moves the player with your music. It uses more battery while the player is open.")
    }

    static var panelTitle: String { String(localized: "Player Effects") }
    static var lead: String { String(localized: "A new way to draw Now Playing, so that it moves with your music. It stays off until you choose an effect.") }
    static var metalTitle: String { String(localized: "Drawn with Metal") }
    static var metal: String {
        String(localized: "With an effect on, the graphics processor (GPU) renders Now Playing live with Metal, Apple's graphics technology, at up to 120 frames per second.")
    }
    static var soundTitle: String { String(localized: "Your Sound Stays the Same") }
    static var sound: String { String(localized: "Effects read the song to follow its notes and drums. They never change what you hear.") }
    static var betaTitle: String { String(localized: "Still a Beta") }
    static var betaText: String { String(localized: "Water is the first effect, and more will join it before the full release. How effects look and work can still change.") }
}
