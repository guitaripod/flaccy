//! The folder the music is in, as every part of the client sees it.

use std::path::{Path, PathBuf};
use std::sync::{Arc, RwLock};

use crate::db::Db;
use flaccy_library::scanner::holds_anything;

/// The music folder in use, shared with the threads that read it or write into
/// it, so a folder chosen in Preferences is theirs from their next song on.
///
/// A folder that was chosen stays the library's while its drive is not
/// connected. Taking another one for it meanwhile would drop every song of the
/// library, and what the person did with them.
#[derive(Clone)]
pub struct MusicFolder(Arc<RwLock<Place>>);

#[derive(Clone, Debug, PartialEq, Eq)]
struct Place {
    path: PathBuf,
    is_chosen: bool,
}

impl MusicFolder {
    /// The folder `chosen` names, or the desktop's own music folder until one is chosen.
    pub fn new(chosen: Option<&str>) -> Self {
        let home = dirs::home_dir().unwrap_or_default();
        Self::among(chosen, dirs::audio_dir(), &home)
    }

    fn among(chosen: Option<&str>, desktop: Option<PathBuf>, home: &Path) -> Self {
        let chosen = chosen.map(str::trim).filter(|chosen| !chosen.is_empty());
        let path = match chosen {
            Some(chosen) => match Path::new(chosen).strip_prefix("~") {
                Ok(inside) => home.join(inside),
                Err(_) => PathBuf::from(chosen),
            },
            None => desktop.filter(|desktop| desktop != home).unwrap_or_else(|| home.join("Music")),
        };
        Self(Arc::new(RwLock::new(Place { path, is_chosen: chosen.is_some() })))
    }

    pub fn choose(&self, path: &Path) {
        *self.0.write().unwrap_or_else(|poisoned| poisoned.into_inner()) = Place { path: path.to_path_buf(), is_chosen: true };
    }

    pub fn path(&self) -> PathBuf {
        self.place().path
    }

    /// The folder for something new. The desktop's own is made when it is
    /// missing; one that was chosen is not, since a folder made in the place of
    /// its drive would pass for the library. Nor is anything put into that place
    /// where it is there without the drive. Answers what to do about it then.
    pub fn for_writing(&self, db: &Db) -> Result<PathBuf, String> {
        let place = self.place();
        let is_missing = place.is_chosen && !place.path.is_dir();
        if is_missing || db.missing_drive_of(&place.path).is_some() {
            return Err(away_message(&place.path));
        }
        Ok(place.path)
    }

    fn place(&self) -> Place {
        self.0.read().unwrap_or_else(|poisoned| poisoned.into_inner()).clone()
    }
}

/// What to do about a music folder that is not there, or is without the songs the library knows. The place of a drive is
/// often there without it, and empty.
pub fn away_message(folder: &Path) -> String {
    let shown = crate::ui::albums::shown_path(folder);
    if holds_anything(folder) {
        format!("Your songs are not in {shown}, so your library stays as it was. Reconnect their drive, or choose your music folder in Preferences.")
    } else if folder.is_dir() {
        format!("{shown} is empty, so your library stays as it was. Reconnect its drive, or choose another music folder in Preferences.")
    } else {
        format!("Can't find {shown}. Reconnect its drive, or choose another music folder in Preferences.")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn folder(chosen: Option<&str>, desktop: Option<&str>) -> MusicFolder {
        MusicFolder::among(chosen, desktop.map(PathBuf::from), Path::new("/home/ada"))
    }

    fn library() -> Db {
        Db::open(Path::new(":memory:")).unwrap()
    }

    #[test]
    fn a_chosen_folder_stays_the_librarys_while_its_drive_is_away() {
        let away = folder(Some("/run/media/ada/Drive/Music"), Some("/"));
        assert_eq!(away.path(), Path::new("/run/media/ada/Drive/Music"));
        assert_eq!(
            away.for_writing(&library()),
            Err("Can't find /run/media/ada/Drive/Music. Reconnect its drive, or choose another music folder in Preferences.".to_owned())
        );
        assert_eq!(folder(Some("~/Songs"), None).path(), Path::new("/home/ada/Songs"));
    }

    #[test]
    fn the_desktops_folder_serves_until_one_is_chosen() {
        assert_eq!(folder(None, Some("/home/ada/Musik")).path(), Path::new("/home/ada/Musik"));
        assert_eq!(folder(None, Some("/home/ada")).path(), Path::new("/home/ada/Music"));
        assert_eq!(folder(Some(" "), None).for_writing(&library()), Ok(PathBuf::from("/home/ada/Music")));
    }

    #[test]
    fn a_folder_chosen_later_is_every_copys() {
        let shared = folder(None, None);
        let worker = shared.clone();
        shared.choose(Path::new("/"));
        assert_eq!(worker.for_writing(&library()), Ok(PathBuf::from("/")));
    }

    #[test]
    fn a_folder_without_the_songs_says_why_that_may_be() {
        let place = std::env::temp_dir().join(format!("flaccy-music-folder-{}", std::process::id()));
        std::fs::create_dir_all(place.join("drive")).unwrap();
        assert!(away_message(&place).starts_with("Your songs are not in "));
        assert!(away_message(&place.join("drive")).contains("drive is empty, so your library stays as it was. Reconnect its drive"));
        assert!(away_message(&place.join("gone")).starts_with("Can't find "));
        std::fs::remove_dir_all(place).unwrap();
    }
}
