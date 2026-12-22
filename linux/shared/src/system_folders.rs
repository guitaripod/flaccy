//! The folders a system keeps for itself among what it stores: the recycle bin of a Windows drive, and the bins, snapshots
//! and thumbnails of network drives. Nothing in there is music to play: it was deleted, or it is a copy of what lies
//! beside it. Mirrored in Swift as `Core/FlaccyCore/Sources/FlaccyCore/Library/SystemFolders.swift`.

const NAMES: [&str; 9] = [
    "$recycle.bin",
    "system volume information",
    "#recycle",
    "@recycle",
    "@eadir",
    "#snapshot",
    "@recently-snapshot",
    "~snapshot",
    "lost+found",
];

/// Whether a folder of this name is one of them, in whatever case the drive spells it.
pub fn is_system_folder(name: &str) -> bool {
    NAMES.iter().any(|known| known.eq_ignore_ascii_case(name))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bins_snapshots_and_thumbnails_are_a_systems_own_in_any_case() {
        for name in ["$RECYCLE.BIN", "System Volume Information", "#recycle", "@Recycle", "@eaDir", "#snapshot", "@Recently-Snapshot", "~snapshot", "lost+found"] {
            assert!(is_system_folder(name), "{name}");
        }
    }

    #[test]
    fn albums_named_after_a_bin_stay() {
        for name in ["Recycler", "Recycled", "Snapshot", "Lost + Found", "Recycle", "$", ""] {
            assert!(!is_system_folder(name), "{name}");
        }
    }
}
