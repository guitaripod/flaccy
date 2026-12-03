import Foundation

/// What a device can be asked to hold: how much of it may go to downloads that are never evicted,
/// and how much of it must stay free for everything else.
///
/// A download is a promise that the file will be there. The cache can be emptied behind the
/// person's back and is capped; a download cannot, so the only honest place to refuse one is
/// before it starts. A machine that streams everything it plays — a Mac on a desk — will
/// otherwise fill itself one song at a time, and nothing ever says so.
public enum RemoteDownloadBudget {

    /// Twenty-five gigabytes of downloads on a device is a library somebody chose; a quarter of a
    /// terabyte is a disk that filled itself.
    public static let defaultCapBytes: Int64 = 25 * 1_073_741_824

    /// Below this, nothing else on the device can work: no build, no export, no update.
    public static let defaultFloorBytes: Int64 = 5 * 1_073_741_824

    public enum Verdict: Equatable, Sendable {
        /// The downloads fit under the cap and leave the floor free.
        case fits
        /// They fit the disk but not the device's allowance of downloads.
        case overCap(excess: Int64)
        /// They would leave the device with less free space than everything else needs.
        case underFloor(shortfall: Int64)
    }

    /// - Parameters:
    ///   - adding: the bytes the downloads being asked for are expected to take.
    ///   - downloaded: the bytes already downloaded on this device, which are never evicted.
    ///   - free: what the device has free right now.
    public static func verdict(
        adding: Int64,
        downloaded: Int64,
        free: Int64,
        capBytes: Int64 = defaultCapBytes,
        floorBytes: Int64 = defaultFloorBytes
    ) -> Verdict {
        let added = max(0, adding)
        let held = max(0, downloaded)
        if held + added > capBytes { return .overCap(excess: held + added - capBytes) }
        if free - added < floorBytes { return .underFloor(shortfall: floorBytes - (free - added)) }
        return .fits
    }
}
