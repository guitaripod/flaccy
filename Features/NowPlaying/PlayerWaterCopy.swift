import UIKit

/// The words of the switch that has the player move with the music.
enum PlayerWaterCopy {

    static var title: String { String(localized: "React to the Music") }

    /// What the switch does and costs, or why it does nothing.
    static var footer: String {
        UIAccessibility.isReduceMotionEnabled
            ? String(localized: "Reduce Motion is on for this device, so the player doesn't move with the music.")
            : String(localized: "The cover floats on water that moves with every note and beat. This uses more battery while the player is open.")
    }
}
