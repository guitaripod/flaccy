import FlaccyCore
import Foundation

/// Where Flaccy Server's synced settings land on this device: Sound Check follows the last device that changed it.
///
/// Only a setting turned on is offered at a new link, at the import's floor stamp: a device that never touched Sound
/// Check holds the default, and offering it would race a device where the person turned it on.
nonisolated struct SyncedSettingsSink: ServerScalarSink {

    func apply(key: String, value: ServerJSON?) {
        guard key == SyncedSettings.soundCheck, let on = value?.bool else { return }
        Task { @MainActor in SoundCheckStore.shared.adoptSynced(on) }
    }

    func importedValues() -> [String: ServerJSON] {
        SoundCheckStore.storedIsOn ? [SyncedSettings.soundCheck: .bool(true)] : [:]
    }
}
