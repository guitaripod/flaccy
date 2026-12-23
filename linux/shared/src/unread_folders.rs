//! The folders of the library a scan could not look into, each with the system's reason: one it has no permission for, or any
//! on a network drive whose connection broke while it was being read. What the library knows of them stays, since nobody has
//! seen that it is gone. Mirrored in Swift as `Core/FlaccyCore/Sources/FlaccyCore/Library/UnreadFolders.swift`.

use std::collections::BTreeMap;

/// The folders by their path in the library, empty for the music folder itself, with the cause of each.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct UnreadFolders(BTreeMap<String, String>);

impl UnreadFolders {
    pub fn note(&mut self, folder: &str, cause: &str) {
        self.0.insert(folder.to_owned(), cause.to_owned());
    }

    /// Whether the song at `path` is in one of them, however deep.
    pub fn hold(&self, path: &str) -> bool {
        !self.0.is_empty() && (self.0.contains_key("") || folders_of(path).any(|folder| self.0.contains_key(folder)))
    }

    /// What a person is told about them and about the `kept` songs the library has in them, or nothing when every folder
    /// was read.
    pub fn describe(&self, kept: usize) -> Option<String> {
        let (folder, cause) = self.0.first_key_value()?;
        let named = if folder.is_empty() { "the music folder" } else { folder };
        let (others, them) = match self.0.len() - 1 {
            0 => (String::new(), "it"),
            1 => (" and another folder".to_owned(), "them"),
            count => (format!(" and {count} other folders"), "them"),
        };
        let kept = match kept {
            0 => String::new(),
            1 => format!(" The song the library has in {them} stays."),
            count => format!(" The {count} songs the library has in {them} stay."),
        };
        Some(format!("Couldn't read {named}{others}: {cause}.{kept}"))
    }
}

/// Every folder above the song at `path`, the outermost first.
pub fn folders_of(path: &str) -> impl Iterator<Item = &str> {
    path.match_indices('/').map(|(end, _)| &path[..end])
}

#[cfg(test)]
mod tests {
    use super::*;

    fn unread(folders: &[&str]) -> UnreadFolders {
        let mut unread = UnreadFolders::default();
        for folder in folders {
            unread.note(folder, "no permission");
        }
        unread
    }

    #[test]
    fn u1_a_song_is_held_by_any_folder_above_it() {
        let unread = unread(&["Band", "Else/Disc 2"]);
        for held in ["Band/1.flac", "Band/Album/Disc 1/1.flac", "Else/Disc 2/1.flac"] {
            assert!(unread.hold(held), "{held}");
        }
        for gone in ["Band.flac", "Bandwagon/1.flac", "Else/1.flac", "Else/Disc 1/1.flac", "Other/Band/1.flac", "1.flac"] {
            assert!(!unread.hold(gone), "{gone}");
        }
    }

    #[test]
    fn u2_a_music_folder_that_cannot_be_read_holds_everything() {
        assert!(unread(&[""]).hold("1.flac") && unread(&[""]).hold("Band/1.flac"));
        assert!(!UnreadFolders::default().hold("1.flac"));
    }

    #[test]
    fn u3_a_mark_on_the_first_letter_does_not_hide_the_folder() {
        assert!(unread(&["Band"]).hold("Band/\u{308}1.flac"));
    }

    #[test]
    fn u4_what_is_said_names_a_folder_the_cause_and_what_stays() {
        assert_eq!(UnreadFolders::default().describe(3), None);
        assert_eq!(unread(&["Band"]).describe(0).as_deref(), Some("Couldn't read Band: no permission."));
        assert_eq!(unread(&["Band"]).describe(1).as_deref(), Some("Couldn't read Band: no permission. The song the library has in it stays."));
        assert_eq!(
            unread(&["Band", "Else"]).describe(12).as_deref(),
            Some("Couldn't read Band and another folder: no permission. The 12 songs the library has in them stay.")
        );
        assert_eq!(unread(&["", "Band", "Else"]).describe(0).as_deref(), Some("Couldn't read the music folder and 2 other folders: no permission."));
    }
}
