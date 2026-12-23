//! Makes playlists of this library from the files other players write. `list`
//! looks up the songs a file names, which takes a moment in a large library and
//! changes nothing, and `save` then puts them in a playlist.
//!
//! The same file imported again, once more of its music is here, fills in the
//! playlist it made, each song in its place. That is the playlist of its name
//! that holds nothing but songs of the file, in the file's order. One that holds
//! anything else stays as it is, and the import gets a number.
//!
//! Mirrors `Core/FlaccyCore/Sources/FlaccyEngine/Library/PlaylistImport.swift`.

use std::collections::HashMap;

use flaccy_shared::home::fold;
use flaccy_shared::playlist_editing;
use flaccy_shared::playlist_file::{self, PlaylistFile};
use flaccy_shared::remote::remote_path::is_remote;

use crate::db::Db;
use crate::library::TrackRow;
use crate::playlist_matcher::{PlaylistMatcher, Song};

/// What a file names, each song once and in its order.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct List {
    pub name: String,
    /// The stored paths of the songs the library has.
    pub found: Vec<String>,
    /// What the file calls the others.
    pub missing: Vec<String>,
}

/// The playlist a list went into, and how many songs that added to it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Saved {
    pub id: i64,
    pub name: String,
    pub added: usize,
}

#[derive(Debug)]
pub struct PlaylistImport<'a> {
    songs: &'a [TrackRow],
    root: Option<&'a str>,
    stored: HashMap<&'a str, usize>,
    matcher: PlaylistMatcher<'a>,
}

impl<'a> PlaylistImport<'a> {
    /// `root` is the library folder, for a list on the same computer whose
    /// paths lead there.
    pub fn new(songs: &'a [TrackRow], root: Option<&'a str>) -> Self {
        let mut stored = HashMap::new();
        for (index, song) in songs.iter().enumerate() {
            stored.entry(song.rel_path.as_str()).or_insert(index);
        }
        let known = songs.iter().map(|song| Song {
            path: (!is_remote(&song.rel_path)).then_some(song.rel_path.as_str()),
            title: &song.title,
            artist: &song.artist,
            album: &song.album,
            seconds: song.duration,
        });
        Self { songs, root, stored, matcher: PlaylistMatcher::new(known.collect()) }
    }

    /// What the playlist file in `data` names, or `None` when it names no
    /// songs. `folder` is where the file lies, for a list whose paths start
    /// there. A file from before Unicode is taken in the reading that finds the
    /// most songs.
    pub fn list(&mut self, data: &[u8], file_name: &str, folder: Option<&str>) -> Option<List> {
        let mut best: Option<List> = None;
        for file in playlist_file::readings(data, file_name) {
            if file.entries.is_empty() {
                continue;
            }
            let list = self.look_up(file, folder);
            if best.as_ref().is_none_or(|best| list.found.len() > best.found.len()) {
                best = Some(list);
            }
        }
        best
    }

    fn look_up(&mut self, file: PlaylistFile, folder: Option<&str>) -> List {
        let (mut found, mut missing) = (Vec::new(), Vec::new());
        for (entry, named) in file.entries.iter().zip(self.matcher.songs(&file.entries)) {
            match self.song_at(&entry.path, folder).or(named) {
                Some(index) => found.push(self.songs[index].rel_path.clone()),
                None => missing.push(entry),
            }
        }
        List { found: once(&found), missing: once(&playlist_file::shown_names(&missing)), name: file.name }
    }

    /// The song `path` leads to letter for letter: by its address on a server,
    /// as Flaccy writes it, or by its place in the library folder.
    fn song_at(&self, path: &str, folder: Option<&str>) -> Option<usize> {
        if is_remote(path) {
            return self.stored.get(path).copied();
        }
        let place = place(path, folder)?;
        self.stored.get(place.strip_prefix(self.root?)?.strip_prefix('/')?).copied()
    }
}

fn once(names: &[String]) -> Vec<String> {
    playlist_editing::addition(&[], names).added
}

/// `path` from the top of the disk, or `None` for one that says nothing without
/// knowing where the list lies.
fn place(path: &str, folder: Option<&str>) -> Option<String> {
    let path = match path.strip_prefix("file://") {
        Some(address) => playlist_file::decoded(address).unwrap_or_else(|| address.to_owned()),
        None => path.to_owned(),
    };
    let whole = match path.starts_with('/') {
        true => path,
        false if path.is_empty() => return None,
        false => format!("{}/{path}", folder?),
    };
    let mut parts = Vec::new();
    for part in whole.split('/') {
        match part {
            "" | "." => {}
            ".." => drop(parts.pop()),
            part => parts.push(part),
        }
    }
    Some(format!("/{}", parts.join("/")))
}

/// Puts what was found of `list` into a playlist and says which, or answers
/// `None` when nothing was, since an empty playlist helps nobody.
pub fn save(list: &List, db: &Db) -> Result<Option<Saved>, rusqlite::Error> {
    if list.found.is_empty() {
        return Ok(None);
    }
    let playlists = db.fetch_playlists();
    let mut name = list.name.clone();
    let mut number = 1;
    loop {
        let mut is_taken = false;
        for playlist in playlists.iter().rev().filter(|playlist| fold(&playlist.name) == fold(&name)) {
            is_taken = true;
            if let Some(added) = db.complete_playlist(playlist.id, &list.found)? {
                return Ok(Some(Saved { id: playlist.id, name: playlist.name.clone(), added: added.len() }));
            }
        }
        if !is_taken {
            let id = db.create_playlist_with_tracks(&name, &list.found)?;
            return Ok(Some(Saved { id, name, added: list.found.len() }));
        }
        number += 1;
        name = format!("{} {number}", list.name);
    }
}

/// The same cases as `PlaylistImportTests.swift`.
#[cfg(test)]
mod tests {
    use super::*;

    const ROAD: [&str; 4] = [
        r"D:\Fjordlines\Northbound.mp3",
        r"D:\Fjordlines\Ferry.mp3",
        r"D:\Fjordlines\Slush.mp3",
        r"D:\Fjordlines\Thaw.mp3",
    ];

    fn library() -> Db {
        Db::open(std::path::Path::new(":memory:")).expect("database")
    }

    fn song_at(title: &str, path: &str) -> TrackRow {
        TrackRow {
            rel_path: path.to_owned(),
            title: title.to_owned(),
            artist: "Ola Hest".to_owned(),
            album: "Fjordlines".to_owned(),
            duration: 200.0,
            ..TrackRow::default()
        }
    }

    fn songs(titles: &[&str]) -> Vec<TrackRow> {
        titles.iter().map(|title| song_at(title, &format!("Ola Hest/Fjordlines/{title}.flac"))).collect()
    }

    fn list_from(lines: &[&str], songs: &[TrackRow], folder: Option<&str>) -> List {
        let mut reader = PlaylistImport::new(songs, Some("/home/ola/Music"));
        reader.list(lines.join("\n").as_bytes(), "Road Trip.m3u", folder).unwrap()
    }

    fn list(lines: &[&str], songs: &[TrackRow]) -> List {
        list_from(lines, songs, None)
    }

    fn titles(db: &Db, playlist: i64) -> Vec<String> {
        let stem = |path: String| path.rsplit('/').next().unwrap().trim_end_matches(".flac").to_owned();
        db.playlist_tracks(playlist).into_iter().map(|row| stem(row.rel_path)).collect()
    }

    #[test]
    fn a_list_becomes_a_playlist_of_the_songs_the_library_has() {
        let db = library();
        let lines = [&ROAD[..], &ROAD[..1]].concat();
        let list = list(&lines, &songs(&["Ferry", "Northbound", "Thaw"]));
        assert_eq!(list.missing, ["Slush"]);
        let saved = save(&list, &db).unwrap().unwrap();
        assert_eq!((saved.name.as_str(), saved.added), ("Road Trip", 3));
        assert_eq!(titles(&db, saved.id), ["Northbound", "Ferry", "Thaw"]);
    }

    #[test]
    fn the_same_file_fills_its_playlist_in_once_more_of_its_music_is_here() {
        let db = library();
        let first = save(&list(&ROAD, &songs(&["Ferry", "Thaw"])), &db).unwrap().unwrap();
        let all = list(&ROAD, &songs(&["Thaw", "Slush", "Northbound", "Ferry"]));
        let second = save(&all, &db).unwrap();
        assert_eq!(second, Some(Saved { id: first.id, name: "Road Trip".to_owned(), added: 2 }));
        assert_eq!(titles(&db, first.id), ["Northbound", "Ferry", "Slush", "Thaw"]);
        assert_eq!(save(&all, &db).unwrap().unwrap().added, 0);
        assert_eq!(titles(&db, first.id), ["Northbound", "Ferry", "Slush", "Thaw"]);
        assert_eq!(db.fetch_playlists().len(), 1);
    }

    #[test]
    fn a_playlist_of_other_songs_keeps_its_name_and_the_list_gets_a_number() {
        let db = library();
        let files = ["Ola Hest/Fjordlines/Slush.flac".to_owned(), "Mine.flac".to_owned()];
        let own = db.create_playlist_with_tracks("road trip", &files).unwrap();
        let all = list(&ROAD, &songs(&["Northbound", "Ferry", "Slush", "Thaw"]));
        let first = save(&list(&ROAD, &songs(&["Ferry"])), &db).unwrap().unwrap();
        assert_eq!(first.name, "Road Trip 2");
        let second = save(&all, &db).unwrap();
        assert_eq!(second, Some(Saved { id: first.id, name: "Road Trip 2".to_owned(), added: 3 }));
        let turned: Vec<i64> = db.playlist_tracks(first.id).iter().rev().map(|row| row.row_id).collect();
        db.reorder_playlist(first.id, &turned).unwrap();
        assert_eq!(save(&all, &db).unwrap().unwrap().name, "Road Trip 3");
        assert_eq!(titles(&db, own), ["Slush", "Mine"]);
        assert_eq!(titles(&db, first.id), ["Thaw", "Slush", "Ferry", "Northbound"]);
    }

    #[test]
    fn a_list_of_music_that_is_not_here_makes_no_playlist() {
        let db = library();
        let lines = [
            "#EXTM3U",
            "#PLAYLIST:Rain",
            "#EXTINF:180,Vera Holt - Puddles",
            "x.mp3",
            "#EXTINF:181,Vera Holt - Puddles",
            "y.mp3",
        ];
        let list = list(&lines, &songs(&["Ferry"]));
        assert_eq!((list.name.as_str(), list.found.len()), ("Rain", 0));
        assert_eq!(list.missing, ["Vera Holt - Puddles"]);
        assert_eq!(save(&list, &db).unwrap(), None);
        assert!(db.fetch_playlists().is_empty());
    }

    #[test]
    fn a_file_that_names_no_songs_is_no_list() {
        let songs = songs(&["Ferry"]);
        let mut reader = PlaylistImport::new(&songs, None);
        assert_eq!(reader.list(b"", "Empty.m3u", None), None);
        assert_eq!(reader.list(b"#EXTM3U\n", "Empty.m3u", None), None);
        assert_eq!(reader.list(b"<?xml version=\"1.0\"?><playlist/>", "Road.xspf", None), None);
        assert_eq!(reader.list(&[0xFF, 0xD8, 0xFF, 0x00], "cover.jpg", None), None);
    }

    #[test]
    fn a_path_that_leads_into_the_library_folder_is_that_very_file() {
        let discs: Vec<TrackRow> =
            ["Box/CD1/01.mp3", "Box/CD2/01.mp3", "Loose/01.mp3"].iter().map(|path| song_at(path, path)).collect();
        for (path, folder, song) in [
            ("01.mp3", Some("/home/ola/Music/Box/CD2"), "Box/CD2/01.mp3"),
            ("../Loose/./01.mp3", Some("/home/ola/Music/Box"), "Loose/01.mp3"),
            ("/home/ola/Music/Box/CD1/01.mp3", Some("/tmp"), "Box/CD1/01.mp3"),
            ("file:///home/ola/Music/Box/CD%31/01.mp3", None, "Box/CD1/01.mp3"),
        ] {
            assert_eq!(list_from(&[path], &discs, folder).found, [song], "{path}");
        }
        assert_eq!(list_from(&["01.mp3"], &discs, Some("/home/ola")).missing, ["01"]);
        assert_eq!(list(&["01.mp3"], &discs).missing, ["01"]);
    }

    #[test]
    fn flaccys_own_list_of_server_songs_finds_them_by_their_address() {
        let there = [song_at("Ferry", "remote://home/7"), song_at("Ferry", "remote://home/8")];
        let lines = ["remote://home/8", "remote://home/7", "remote://home/9", "8"];
        assert_eq!(list(&lines, &there).found, ["remote://home/8", "remote://home/7"]);
    }

    #[test]
    fn an_old_list_is_read_in_the_code_page_that_finds_its_songs() {
        let songs = songs(&["Лодка", "Причал"]);
        let cyrillic = [&[0xCB, 0xEE, 0xE4, 0xEA, 0xE0], &b".mp3\n"[..], &[0xCF, 0xF0, 0xE8, 0xF7, 0xE0, 0xEB], b".mp3\nx.mp3"];
        let list = PlaylistImport::new(&songs, None).list(&cyrillic.concat(), "Лето.m3u", None).unwrap();
        assert_eq!(list.found, ["Ola Hest/Fjordlines/Лодка.flac", "Ola Hest/Fjordlines/Причал.flac"]);
        assert_eq!(list.missing, ["x"]);
    }
}
