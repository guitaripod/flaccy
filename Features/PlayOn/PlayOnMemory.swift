import Foundation

/// The device this one controls, kept for half an hour past the app's end: iOS ends an app it put to sleep whenever it needs the
/// memory, and the lock screen's buttons then start it anew, which must not turn a remote back into a player.
enum PlayOnMemory {

    private static let key = "flaccy.playOn.controlled"
    private static let lifetime: TimeInterval = 30 * 60

    static var device: String? {
        get {
            guard let kept = UserDefaults.standard.dictionary(forKey: key), let device = kept["device"] as? String,
                  let at = kept["at"] as? Date, abs(at.timeIntervalSinceNow) < lifetime
            else { return nil }
            return device
        }
        set {
            guard let newValue else { return UserDefaults.standard.removeObject(forKey: key) }
            UserDefaults.standard.set(["device": newValue, "at": Date()], forKey: key)
        }
    }

    /// Starts the half hour again, as the app leaves the screen.
    static func touch() {
        guard let device else { return }
        self.device = device
    }
}
