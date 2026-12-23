import Foundation

/// When a folder that keeps changing is due to be read: once it has come to rest, so a song is not read while it is being
/// copied, or when that takes longer than there is patience for. Somebody may be copying a library in for hours, and would
/// like to see the first of it. Mirrors `Pace` in `linux/library/src/folder_watch.rs`.
public struct FolderPatience: Sendable {

    /// How long nothing has changed when the folder has come to rest.
    public static let rest: Duration = .seconds(3)
    /// How long that is waited for at first and at most, twice as long every time it was in vain.
    public static let first: Duration = .seconds(15)
    public static let longest: Duration = .seconds(15 * 60)

    private var patience = FolderPatience.first
    private var changingSince: ContinuousClock.Instant?
    private var lastChange: ContinuousClock.Instant?

    public init() {}

    /// Takes note of a change and answers when the folder is due, unless it changes again before that.
    public mutating func changed(at now: ContinuousClock.Instant) -> ContinuousClock.Instant {
        let since = changingSince ?? now
        changingSince = since
        lastChange = now
        return min(now + Self.rest, since + patience)
    }

    /// Begins anew now that the folder is read, and answers whether it was still changing. What was written a moment ago may
    /// then be half there and is left for the next time, which has to come even if nothing else changes.
    public mutating func isStillChanging(at now: ContinuousClock.Instant) -> Bool {
        let isChanging = lastChange.map { now < $0 + Self.rest } ?? false
        patience = isChanging ? min(patience * 2, Self.longest) : Self.first
        changingSince = nil
        return isChanging
    }
}
