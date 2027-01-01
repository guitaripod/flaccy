import UIKit

/// Whether the player moves with the music: the cover then floats on water that every note and drum reaches. On until a
/// person says otherwise.
enum PlayerWaterSetting {

    static let didChange = Notification.Name("PlayerWaterSettingDidChange")

    private static let stillKey = "player.water.still"

    static var isOn: Bool {
        #if DEBUG
        if let posed { return posed }
        #endif
        return !UserDefaults.standard.bool(forKey: stillKey)
    }

    static func setOn(_ on: Bool) {
        guard on != isOn else { return }
        UserDefaults.standard.set(!on, forKey: stillKey)
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    /// The switch for it, wherever one stands. It does nothing while the device keeps everything still.
    static func makeSwitch() -> UISwitch {
        let toggle = UISwitch()
        toggle.isOn = isOn
        toggle.isEnabled = !UIAccessibility.isReduceMotionEnabled
        toggle.accessibilityLabel = PlayerWaterCopy.title
        toggle.addAction(UIAction { action in
            guard let toggle = action.sender as? UISwitch else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            setOn(toggle.isOn)
            if !toggle.isOn { FlaccyLifestream.used(.waterOff) }
        }, for: .valueChanged)
        return toggle
    }

    #if DEBUG
    /// What a measurement shows instead of what the person chose, which stays as it is: `FLACCY_WATER=on` or `off` in a debug
    /// launch's environment, or ``pose(_:)`` while the app runs.
    private static var posed: Bool? = switch ProcessInfo.processInfo.environment["FLACCY_WATER"] {
    case "on": true
    case "off": false
    default: nil
    }

    static func pose(_ on: Bool?) {
        posed = on
        NotificationCenter.default.post(name: didChange, object: nil)
    }
    #endif
}
