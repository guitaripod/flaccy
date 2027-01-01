import FlaccyCore
import Foundation

/// How the floating lyrics behave, which stays on the device it was chosen on. Nothing floats unless it is asked for.
enum FloatingLyricsSetting {

    static let didChange = Notification.Name("flaccy.floatingLyricsSettingDidChange")

    private static let opensKey = "flaccy.floatingLyrics.opensWhenLeaving"
    private static let clicksKey = "flaccy.floatingLyrics.letsClicksThrough"
    private static let groundKey = "flaccy.floatingLyrics.ground"

    /// Whether the words float by themselves when Flaccy is left.
    static var opensWhenLeaving: Bool {
        get { UserDefaults.standard.bool(forKey: opensKey) }
        set { set(newValue, opensKey) }
    }

    /// Whether the Mac's window leaves every click to what is under it.
    static var letsClicksThrough: Bool {
        get { UserDefaults.standard.bool(forKey: clicksKey) }
        set { set(newValue, clicksKey) }
    }

    /// How solid the ground behind the Mac's words is, from 0 to 1.
    static var ground: Double {
        get { UserDefaults.standard.object(forKey: groundKey) as? Double ?? 0.9 }
        set { set(min(max(newValue, 0), 1), groundKey) }
    }

    private static func set(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
        NotificationCenter.default.post(name: didChange, object: nil)
    }
}
