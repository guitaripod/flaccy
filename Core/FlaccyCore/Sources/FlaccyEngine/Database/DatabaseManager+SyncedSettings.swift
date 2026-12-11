import FlaccyCore
import Foundation
import GRDB

extension DatabaseManager {

    /// Queues a synced setting (`SyncedSettings`) for Flaccy Server after the person changed it here. Mirrors
    /// `record_scalar` in the Linux client.
    public func recordSyncedSetting(key: String, value: ServerJSON) throws {
        try dbQueue.write { db in
            try ServerSyncRecorder(db, gate: serverSyncGate)?.scalar(key: key, value: value)
        }
    }
}
