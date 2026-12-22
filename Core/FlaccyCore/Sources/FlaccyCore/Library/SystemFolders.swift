import Foundation

/// The folders a system keeps for itself among what it stores: the recycle bin
/// of a Windows drive, and the bins, snapshots and thumbnails of network drives.
/// Nothing in there is music to play: it was deleted, or it is a copy of what
/// lies beside it. Mirrored in Rust as `linux/shared/src/system_folders.rs`.
public enum SystemFolders {

    private static let names: Set<String> = [
        "$recycle.bin",
        "system volume information",
        "#recycle",
        "@recycle",
        "@eadir",
        "#snapshot",
        "@recently-snapshot",
        "~snapshot",
        "lost+found",
    ]

    /// Whether a folder of this name is one of them, in whatever case the drive
    /// spells it.
    public static func contains(_ name: String) -> Bool {
        names.contains(name.lowercased())
    }
}
