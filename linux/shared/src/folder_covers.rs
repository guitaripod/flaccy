//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Library/FolderCovers.swift`.
//!
//! Which picture lying beside the songs is their album's cover, for an album
//! whose files carry none of their own.
//!
//! Rippers and stores write the cover as `cover.jpg` or `folder.jpg` next to
//! the music, and many write it nowhere else. A picture is used only when it
//! says it is a cover (`artwork_local::cover`), and only by the release most of
//! the songs in and under its folder belong to, so one lying in a folder of
//! loose songs lands on none of them. A song looks in its own folder; the
//! folder of one disc of a set looks in the folder around it as well, where a
//! set keeps its one cover. An artist's folder and the top of the library are
//! not asked, because a picture there belongs to no particular release. A folder
//! with discs right in it is a set's own, whatever its name.

use std::collections::HashMap;

use crate::artwork_local;

const DISC_WORDS: [&str; 4] = ["disc", "disk", "cd", "lp"];

struct Owner {
    release: String,
    is_alone: bool,
}

pub struct FolderCovers {
    pictures: HashMap<String, String>,
    owners: HashMap<String, Owner>,
}

impl FolderCovers {
    /// `names` are the pictures found in each folder, by the folder's path
    /// under the library root. `songs` are all songs of that library: the path
    /// each lies at and the release it is filed under, however the caller
    /// spells one.
    pub fn new<'a>(
        names: &HashMap<String, Vec<String>>,
        songs: impl IntoIterator<Item = (&'a str, &'a str)>,
    ) -> Self {
        let pictures: HashMap<String, String> = names
            .iter()
            .filter_map(|(folder, names)| Some((folder.clone(), artwork_local::cover(names)?)))
            .collect();
        let mut tallies: HashMap<&str, HashMap<&str, usize>> = HashMap::new();
        for (path, release) in songs {
            let mut folder = folder_of(path);
            while !folder.is_empty() {
                if pictures.contains_key(folder) {
                    *tallies.entry(folder).or_default().entry(release).or_default() += 1;
                }
                folder = folder_of(folder);
            }
        }
        let owners = tallies
            .into_iter()
            .filter_map(|(folder, tally)| Some((folder.to_string(), owner(&tally)?)))
            .collect();
        Self { pictures, owners }
    }

    /// The path under the library root of the picture that is the cover of the
    /// song at `path`, filed under `release`.
    pub fn picture(&self, path: &str, release: &str) -> Option<String> {
        let own = folder_of(path);
        if is_disc(own) {
            self.disc_picture(own, folder_of(own), release)
        } else {
            self.picture_in(own, release)
        }
    }

    /// The set's one cover before the disc's own, unless the folder around
    /// holds other releases too: a box of several albums has a picture of the
    /// box there, and each album its own beside its songs.
    fn disc_picture(&self, own: &str, around: &str, release: &str) -> Option<String> {
        let shared = self.picture_in(around, release);
        if self.owners.get(around).is_some_and(|owner| owner.is_alone) && shared.is_some() {
            return shared;
        }
        self.picture_in(own, release).or(shared)
    }

    fn picture_in(&self, folder: &str, release: &str) -> Option<String> {
        let name = self.pictures.get(folder)?;
        (self.owners.get(folder)?.release == release).then(|| format!("{folder}/{name}"))
    }
}

/// The folders whose pictures a song at `path` may use, which a caller checks
/// before it gathers every song.
pub fn places(path: &str) -> Vec<&str> {
    let own = folder_of(path);
    let around = if is_disc(own) { folder_of(own) } else { "" };
    [own, around].into_iter().filter(|folder| !folder.is_empty()).collect()
}

fn owner(tally: &HashMap<&str, usize>) -> Option<Owner> {
    let songs: usize = tally.values().sum();
    let (release, _) = tally.iter().find(|(_, count)| **count * 2 > songs)?;
    Some(Owner {
        release: release.to_string(),
        is_alone: tally.len() == 1,
    })
}

/// The path of the folder around `path`, empty at the top of the library.
fn folder_of(path: &str) -> &str {
    path.rfind('/').map_or("", |slash| &path[..slash])
}

/// Whether a folder's name says it holds one disc of a set: `CD1`, `Disc 2`,
/// `disk_03`, `LP 1 (Side A)`.
fn is_disc(folder: &str) -> bool {
    let name = folder.rsplit('/').next().unwrap_or_default().to_lowercase();
    DISC_WORDS.iter().any(|word| {
        name.strip_prefix(word).is_some_and(|rest| {
            rest.trim_start_matches([' ', '-', '_', '.', '#'])
                .starts_with(|c: char| c.is_ascii_digit())
        })
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn covers(names: &[(&str, &[&str])], songs: &[(&str, &str)]) -> FolderCovers {
        let names = names
            .iter()
            .map(|(folder, names)| (folder.to_string(), names.iter().map(|name| name.to_string()).collect()))
            .collect();
        FolderCovers::new(&names, songs.iter().copied())
    }

    #[test]
    fn f1_the_cover_beside_the_songs_is_theirs() {
        let covers = covers(
            &[("Artist/Album", &["back.jpg", "cover.jpg", "01.flac"])],
            &[("Artist/Album/01.flac", "a"), ("Artist/Album/02.flac", "a")],
        );
        assert_eq!(covers.picture("Artist/Album/01.flac", "a").as_deref(), Some("Artist/Album/cover.jpg"));
        assert_eq!(covers.picture("Artist/Album/02.flac", "a").as_deref(), Some("Artist/Album/cover.jpg"));
        assert_eq!(covers.picture("Artist/Album/02.flac", "b"), None);
    }

    #[test]
    fn f2_a_picture_that_does_not_say_it_is_a_cover_is_left_alone() {
        let covers = covers(&[("Album", &["booklet.jpg", "IMG_2041.jpg", "back cover.jpg"])], &[("Album/01.flac", "a")]);
        assert_eq!(covers.picture("Album/01.flac", "a"), None);
    }

    #[test]
    fn f3_a_picture_among_loose_songs_belongs_to_the_release_most_of_them_are_of() {
        let names: &[(&str, &[&str])] = &[("Downloads", &["cover.jpg"])];
        let scattered = covers(
            names,
            &[("Downloads/1.mp3", "a"), ("Downloads/2.mp3", "b"), ("Downloads/3.mp3", "c"), ("Downloads/4.mp3", "c")],
        );
        for (path, release) in [("Downloads/1.mp3", "a"), ("Downloads/3.mp3", "c")] {
            assert_eq!(scattered.picture(path, release), None);
        }
        let mostly = covers(
            names,
            &[("Downloads/1.mp3", "a"), ("Downloads/2.mp3", "c"), ("Downloads/3.mp3", "c"), ("Downloads/4.mp3", "c")],
        );
        assert_eq!(mostly.picture("Downloads/2.mp3", "c").as_deref(), Some("Downloads/cover.jpg"));
        assert_eq!(mostly.picture("Downloads/1.mp3", "a"), None);
    }

    #[test]
    fn f4_an_artist_folder_and_the_top_of_the_library_are_never_asked() {
        let covers = covers(
            &[("", &["cover.jpg"]), ("Artist", &["folder.jpg"])],
            &[("Artist/Album/01.flac", "a"), ("Artist/Album/02.flac", "a"), ("loose.flac", "a")],
        );
        assert_eq!(covers.picture("Artist/Album/01.flac", "a"), None);
        assert_eq!(covers.picture("loose.flac", "a"), None);
    }

    #[test]
    fn f5_the_discs_of_a_set_share_the_cover_around_them() {
        let covers = covers(
            &[("Set", &["folder.jpg"]), ("Set/CD1", &["cover.jpg"])],
            &[("Set/CD1/01.flac", "a"), ("Set/CD2/01.flac", "a")],
        );
        assert_eq!(covers.picture("Set/CD1/01.flac", "a").as_deref(), Some("Set/folder.jpg"));
        assert_eq!(covers.picture("Set/CD2/01.flac", "a").as_deref(), Some("Set/folder.jpg"));
    }

    #[test]
    fn f6_the_albums_of_a_box_keep_their_own_covers() {
        let covers = covers(
            &[("Box", &["folder.jpg"]), ("Box/CD1", &["cover.jpg"]), ("Box/CD2", &["cover.jpg"])],
            &[("Box/CD1/01.flac", "a"), ("Box/CD1/02.flac", "a"), ("Box/CD2/01.flac", "b")],
        );
        assert_eq!(covers.picture("Box/CD1/01.flac", "a").as_deref(), Some("Box/CD1/cover.jpg"));
        assert_eq!(covers.picture("Box/CD2/01.flac", "b").as_deref(), Some("Box/CD2/cover.jpg"));
    }

    #[test]
    fn f7_a_bonus_disc_with_a_title_of_its_own_does_not_take_the_set_apart() {
        let covers = covers(
            &[("Set", &["cover.jpg"])],
            &[("Set/CD1/01.flac", "a"), ("Set/CD1/02.flac", "a"), ("Set/CD2/01.flac", "bonus")],
        );
        assert_eq!(covers.picture("Set/CD1/01.flac", "a").as_deref(), Some("Set/cover.jpg"));
        assert_eq!(covers.picture("Set/CD2/01.flac", "bonus"), None);
    }

    #[test]
    fn f8_only_a_folder_named_for_a_disc_looks_around_itself() {
        for name in ["CD1", "cd 2", "Disc 2", "disk_03", "LP 1 (Side A)", "Disc.4 - Live", "CD#5"] {
            let song = format!("Set/{name}/01.flac");
            let covers = covers(&[("Set", &["cover.jpg"])], &[(song.as_str(), "a")]);
            assert_eq!(covers.picture(&song, "a").as_deref(), Some("Set/cover.jpg"), "{name}");
            assert_eq!(places(&song), vec![format!("Set/{name}").as_str(), "Set"], "{name}");
        }
        for name in ["CD", "Discovery", "Disco 3", "CDs 1", "1999", "Bonus"] {
            let song = format!("Set/{name}/01.flac");
            let covers = covers(&[("Set", &["cover.jpg"])], &[(song.as_str(), "a")]);
            assert_eq!(covers.picture(&song, "a"), None, "{name}");
            assert_eq!(places(&song), vec![format!("Set/{name}").as_str()], "{name}");
        }
        assert_eq!(places("CD1/01.flac"), vec!["CD1"]);
        assert!(places("01.flac").is_empty());
    }
}
