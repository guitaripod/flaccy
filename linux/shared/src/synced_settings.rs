//! The settings that follow the person to every device through Flaccy Server, each a `pref/` scalar. Mirrors
//! `SyncedSettings` in the Apple clients.

/// Sound Check on or off, a JSON boolean.
pub const SOUND_CHECK: &str = "pref/sound-check";

/// Whether `key` names one of the synced settings, the scalars the interface applies when a pull changes them.
pub fn is_synced_setting(key: &str) -> bool {
    key == SOUND_CHECK
}
