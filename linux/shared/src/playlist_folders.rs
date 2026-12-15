//! How one level of playlist folders and the playlists inside them are ordered.
//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Playlists/PlaylistFolders.swift`.

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Folder {
    pub id: i64,
    pub name: String,
    pub position: i64,
    pub created_at: i64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Playlist {
    pub id: i64,
    pub folder_id: Option<i64>,
    pub created_at: i64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Group {
    pub folder: Option<Folder>,
    pub smart_playlist_ids: Vec<i64>,
    pub playlist_ids: Vec<i64>,
}

pub fn ordered_folders(folders: &[Folder]) -> Vec<Folder> {
    let mut ordered = folders.to_vec();
    ordered.sort_by(|a, b| {
        a.position
            .cmp(&b.position)
            .then(a.created_at.cmp(&b.created_at))
            .then(a.id.cmp(&b.id))
    });
    ordered
}

/// The root group first (smart playlists, then unfiled playlists, newest
/// first), then one group per folder in folder order, each holding its
/// playlists newest first. A playlist whose folder is gone belongs to root.
pub fn groups(
    folders: &[Folder],
    playlists: &[Playlist],
    smart_playlist_ids: &[i64],
) -> Vec<Group> {
    let ordered = ordered_folders(folders);
    let newest_first = |a: &Playlist, b: &Playlist| {
        b.created_at
            .cmp(&a.created_at)
            .then(b.id.cmp(&a.id))
    };
    let mut root: Vec<&Playlist> = playlists
        .iter()
        .filter(|playlist| match playlist.folder_id {
            Some(folder_id) => !ordered.iter().any(|folder| folder.id == folder_id),
            None => true,
        })
        .collect();
    root.sort_by(|a, b| newest_first(a, b));
    let mut result = vec![Group {
        folder: None,
        smart_playlist_ids: smart_playlist_ids.to_vec(),
        playlist_ids: root.into_iter().map(|playlist| playlist.id).collect(),
    }];
    for folder in ordered {
        let mut members: Vec<&Playlist> = playlists
            .iter()
            .filter(|playlist| playlist.folder_id == Some(folder.id))
            .collect();
        members.sort_by(|a, b| newest_first(a, b));
        result.push(Group {
            folder: Some(folder),
            smart_playlist_ids: Vec::new(),
            playlist_ids: members.into_iter().map(|playlist| playlist.id).collect(),
        });
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    fn folder(id: i64, name: &str, position: i64, created_at: i64) -> Folder {
        Folder {
            id,
            name: name.to_string(),
            position,
            created_at,
        }
    }

    fn playlist(id: i64, folder_id: Option<i64>, created_at: i64) -> Playlist {
        Playlist {
            id,
            folder_id,
            created_at,
        }
    }

    #[test]
    fn folders_order_by_position_then_created_at_then_id() {
        let folders = vec![
            folder(4, "Late", 2, 10),
            folder(3, "Same Position Later", 1, 20),
            folder(2, "Same Position Earlier", 1, 5),
            folder(1, "Tie", 1, 5),
            folder(5, "First", 0, 99),
        ];
        let ids: Vec<i64> = ordered_folders(&folders).into_iter().map(|f| f.id).collect();
        assert_eq!(ids, [5, 1, 2, 3, 4]);
    }

    #[test]
    fn groups_keep_newest_first_and_unknown_folders_in_root() {
        let folders = vec![folder(10, "Road", 0, 1), folder(20, "Gym", 1, 2)];
        let playlists = vec![
            playlist(1, None, 100),
            playlist(2, Some(10), 30),
            playlist(3, Some(20), 80),
            playlist(4, Some(99), 50),
            playlist(5, Some(10), 60),
            playlist(6, None, 50),
        ];
        let grouped = groups(&folders, &playlists, &[]);
        let folder_ids: Vec<Option<i64>> = grouped.iter().map(|g| g.folder.as_ref().map(|f| f.id)).collect();
        assert_eq!(folder_ids, [None, Some(10), Some(20)]);
        assert_eq!(grouped[0].playlist_ids, [1, 6, 4]);
        assert_eq!(grouped[1].playlist_ids, [5, 2]);
        assert_eq!(grouped[2].playlist_ids, [3]);
    }

    #[test]
    fn smart_playlists_stay_above_unfiled_in_root_only() {
        let folders = vec![folder(10, "Road", 0, 1)];
        let playlists = vec![playlist(1, None, 100), playlist(2, Some(10), 10)];
        let grouped = groups(&folders, &playlists, &[7, 8]);
        assert_eq!(grouped[0].smart_playlist_ids, [7, 8]);
        assert_eq!(grouped[0].playlist_ids, [1]);
        assert!(grouped[1].smart_playlist_ids.is_empty());
        assert_eq!(grouped[1].playlist_ids, [2]);
    }

    #[test]
    fn empty_folders_still_have_a_group_with_no_playlists() {
        let folders = vec![folder(10, "Empty", 0, 1)];
        let grouped = groups(&folders, &[], &[]);
        assert_eq!(grouped.len(), 2);
        assert!(grouped[0].folder.is_none());
        assert!(grouped[0].playlist_ids.is_empty());
        assert_eq!(grouped[1].folder.as_ref().map(|f| f.id), Some(10));
        assert!(grouped[1].playlist_ids.is_empty());
    }

    #[test]
    fn equal_timestamps_break_ties_by_id_descending() {
        let playlists = vec![playlist(1, None, 5), playlist(3, None, 5), playlist(2, None, 5)];
        let grouped = groups(&[], &playlists, &[]);
        assert_eq!(grouped[0].playlist_ids, [3, 2, 1]);
    }
}
