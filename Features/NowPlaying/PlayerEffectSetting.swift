import UIKit

/// What can move the player with the music. Each is drawn by the graphics processor over the whole player.
enum PlayerEffect: String, CaseIterable {
    case water
}

/// Which effect the player wears. None until a person chooses one: effects are a beta.
enum PlayerEffectSetting {

    static let didChange = Notification.Name("PlayerEffectSettingDidChange")

    private static let key = "player.effect"

    static var current: PlayerEffect? {
        #if DEBUG
        if let posed { return posed.effect }
        #endif
        return UserDefaults.standard.string(forKey: key).flatMap(PlayerEffect.init)
    }

    /// The effect that is drawn. The device's Reduce Motion wins over what the person chose here, which is kept.
    static var worn: PlayerEffect? {
        UIAccessibility.isReduceMotionEnabled ? nil : current
    }

    static func choose(_ effect: PlayerEffect?) {
        guard effect != current else { return }
        UserDefaults.standard.set(effect?.rawValue, forKey: key)
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    /// Off and every effect, the chosen one ticked. They cannot be chosen while the device keeps everything still.
    static func makeChoices() -> [UIAction] {
        let choices: [PlayerEffect?] = [nil] + PlayerEffect.allCases
        return choices.map { effect in
            let action = UIAction(
                title: PlayerEffectCopy.name(effect),
                image: UIImage(systemName: PlayerEffectCopy.symbol(effect)),
                attributes: UIAccessibility.isReduceMotionEnabled ? .disabled : [],
                state: effect == current ? .on : .off
            ) { _ in
                UISelectionFeedbackGenerator().selectionChanged()
                choose(effect)
            }
            action.accessibilityIdentifier = "playerEffect.\(effect?.rawValue ?? "off")"
            return action
        }
    }

    #if DEBUG
    private struct Pose {
        let effect: PlayerEffect?
    }

    /// What a measurement shows instead of what the person chose, which stays as it is: `FLACCY_WATER=on` or `off` in a debug
    /// launch's environment, or ``pose(_:)`` while the app runs.
    private static var posed: Pose? = switch ProcessInfo.processInfo.environment["FLACCY_WATER"] {
    case "on": Pose(effect: .water)
    case "off": Pose(effect: nil)
    default: nil
    }

    static func pose(_ effect: PlayerEffect?) {
        posed = Pose(effect: effect)
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    static func endPose() {
        posed = nil
        NotificationCenter.default.post(name: didChange, object: nil)
    }
    #endif
}
