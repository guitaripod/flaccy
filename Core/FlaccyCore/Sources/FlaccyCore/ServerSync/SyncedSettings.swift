import Foundation

/// The settings that follow the person to every device through Flaccy Server, each a `pref/` scalar. Mirrors
/// `flaccy_shared::synced_settings` in the Linux client.
public enum SyncedSettings {

    /// Sound Check on or off, a JSON boolean.
    public static let soundCheck = "pref/sound-check"
}
