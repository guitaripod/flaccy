use crate::db::ScrobbleRow;
use crate::library::{Album, Track};
use crate::station;
use flaccy_shared::day_order;
use std::collections::{HashMap, HashSet};

const MAX_TRACKS: usize = 50;
const MIN_TRACKS: usize = 8;
const MIN_ALBUM_SONGS: usize = 5;

#[derive(Clone)]
pub struct SuggestedPlaylist {
    pub id: &'static str,
    pub title: String,
    pub subtitle: String,
    #[allow(dead_code)]
    pub icon_name: &'static str,
    pub tracks: Vec<Track>,
}

/// An album as the main thread hands it to the worker that builds the mixes:
/// its songs named by path, so no song is copied there a second time.
pub struct AlbumPaths {
    title: String,
    artist: String,
    songs: Vec<String>,
}

pub fn album_paths(albums: &[Album]) -> Vec<AlbumPaths> {
    albums
        .iter()
        .map(|album| AlbumPaths {
            title: album.title.clone(),
            artist: album.artist.clone(),
            songs: album.tracks.iter().map(|track| track.rel_path.clone()).collect(),
        })
        .collect()
}

/// The library's albums for Tonight's Spin, and whether each of their songs
/// plays once, as Clean Library shows them.
pub struct Shelf {
    albums: Vec<Album>,
    each_song_once: bool,
}

impl Shelf {
    /// The albums `paths` name, filled from `library`, which holds every song.
    pub fn new(paths: Vec<AlbumPaths>, library: &[Track], each_song_once: bool) -> Self {
        let by_path: HashMap<&str, &Track> = library
            .iter()
            .map(|track| (track.rel_path.as_str(), track))
            .collect();
        let albums = paths
            .into_iter()
            .map(|album| Album {
                title: album.title,
                artist: album.artist,
                year: None,
                genre: None,
                tracks: album
                    .songs
                    .iter()
                    .filter_map(|path| by_path.get(path.as_str()).copied().cloned())
                    .collect(),
            })
            .collect();
        Self {
            albums,
            each_song_once,
        }
    }
}

/// Port of the iOS SuggestedPlaylistService: Heavy Rotation, Crate Dig,
/// On Repeat, Rediscover, and Tonight's Spin from local scrobble history
/// intersected with the tracks the user actually owns. `offset` is the local
/// UTC offset in seconds, which decides the listening day Tonight's Spin and
/// Crate Dig hold for.
pub fn build(
    pool: &[Track],
    shelf: &Shelf,
    rows: &[ScrobbleRow],
    now_unix: i64,
    offset: i32,
) -> Vec<SuggestedPlaylist> {
    if pool.is_empty() || rows.is_empty() {
        return Vec::new();
    }

    let mut pool_by_key: HashMap<String, Track> = HashMap::new();
    for track in pool {
        pool_by_key
            .entry(station::track_key(&track.title, &track.artist))
            .or_insert_with(|| track.clone());
    }

    let day = day_order::day_of(now_unix, i64::from(offset));
    let recent_cutoff = now_unix - 90 * 86_400;
    let month_cutoff = now_unix - 30 * 86_400;

    let mut all_counts: HashMap<String, i64> = HashMap::new();
    let mut recent_counts: HashMap<String, i64> = HashMap::new();
    let mut month_counts: HashMap<String, i64> = HashMap::new();
    let mut artist_counts: HashMap<String, i64> = HashMap::new();
    for row in rows {
        let key = station::track_key(&row.title, &row.artist);
        *all_counts.entry(key.clone()).or_insert(0) += 1;
        *artist_counts.entry(row.artist.to_lowercase()).or_insert(0) += 1;
        if row.timestamp_unix >= recent_cutoff {
            *recent_counts.entry(key.clone()).or_insert(0) += 1;
        }
        if row.timestamp_unix >= month_cutoff {
            *month_counts.entry(key).or_insert(0) += 1;
        }
    }

    let mut suggestions = Vec::new();
    if let Some(heavy) = heavy_rotation(&pool_by_key, &month_counts, &all_counts) {
        suggestions.push(heavy);
    }
    if let Some(dig) = crate_dig(pool, &all_counts, day) {
        suggestions.push(dig);
    }
    if let Some(repeat_artist) = on_repeat(pool, &artist_counts, &all_counts) {
        suggestions.push(repeat_artist);
    }
    if let Some(rediscover) = rediscover(&pool_by_key, &all_counts, &recent_counts) {
        suggestions.push(rediscover);
    }
    if let Some(spin) = tonights_spin(shelf, &all_counts, &recent_counts, day) {
        suggestions.push(spin);
    }
    suggestions
}

fn ordered_owned_tracks(
    pool_by_key: &HashMap<String, Track>,
    counts: &HashMap<String, i64>,
) -> Vec<Track> {
    let mut entries: Vec<(&String, &i64)> = counts.iter().collect();
    entries.sort_by(|a, b| b.1.cmp(a.1).then_with(|| a.0.cmp(b.0)));
    entries
        .into_iter()
        .filter_map(|(key, _)| pool_by_key.get(key).cloned())
        .collect()
}

fn heavy_rotation(
    pool_by_key: &HashMap<String, Track>,
    month_counts: &HashMap<String, i64>,
    all_counts: &HashMap<String, i64>,
) -> Option<SuggestedPlaylist> {
    let use_month = month_counts.values().sum::<i64>() >= MIN_TRACKS as i64;
    let counts = if use_month { month_counts } else { all_counts };
    let subtitle = if use_month {
        "Your most-played this month"
    } else {
        "The songs you keep coming back to"
    };
    let ordered = ordered_owned_tracks(pool_by_key, counts);
    let mut tracks = station::spaced_by_artist(ordered.into_iter().take(MAX_TRACKS * 2).collect());
    tracks.truncate(MAX_TRACKS);
    if tracks.len() < MIN_TRACKS {
        return None;
    }
    Some(SuggestedPlaylist {
        id: "heavy-rotation",
        title: "Heavy Rotation".to_string(),
        subtitle: subtitle.to_string(),
        icon_name: "flaccy-sun-symbolic",
        tracks,
    })
}

fn on_repeat(
    pool: &[Track],
    artist_counts: &HashMap<String, i64>,
    all_counts: &HashMap<String, i64>,
) -> Option<SuggestedPlaylist> {
    let mut ranked: Vec<(&String, &i64)> = artist_counts.iter().collect();
    ranked.sort_by(|a, b| b.1.cmp(a.1).then_with(|| a.0.cmp(b.0)));
    for (artist_lower, _) in ranked.into_iter().take(8) {
        let owned: Vec<Track> = pool
            .iter()
            .filter(|t| t.artist.to_lowercase() == *artist_lower)
            .cloned()
            .collect();
        if owned.len() < MIN_TRACKS {
            continue;
        }
        let mut ordered = owned;
        ordered.sort_by(|a, b| {
            let ca = all_counts
                .get(&station::track_key(&a.title, &a.artist))
                .unwrap_or(&0);
            let cb = all_counts
                .get(&station::track_key(&b.title, &b.artist))
                .unwrap_or(&0);
            cb.cmp(ca)
        });
        ordered.truncate(MAX_TRACKS);
        let display_artist = ordered
            .first()
            .map(|t| t.artist.clone())
            .unwrap_or_else(|| artist_lower.clone());
        return Some(SuggestedPlaylist {
            id: "on-repeat",
            title: "On Repeat".to_string(),
            subtitle: format!("The best of {display_artist}"),
            icon_name: "flaccy-repeat-symbolic",
            tracks: ordered,
        });
    }
    None
}

fn rediscover(
    pool_by_key: &HashMap<String, Track>,
    all_counts: &HashMap<String, i64>,
    recent_counts: &HashMap<String, i64>,
) -> Option<SuggestedPlaylist> {
    let filtered: HashMap<String, i64> = all_counts
        .iter()
        .filter(|(key, count)| **count >= 3 && recent_counts.get(*key).copied().unwrap_or(0) == 0)
        .map(|(k, v)| (k.clone(), *v))
        .collect();
    let ordered = ordered_owned_tracks(pool_by_key, &filtered);
    let mut tracks = station::spaced_by_artist(ordered.into_iter().take(MAX_TRACKS * 2).collect());
    tracks.truncate(MAX_TRACKS);
    if tracks.len() < MIN_TRACKS {
        return None;
    }
    Some(SuggestedPlaylist {
        id: "rediscover",
        title: "Rediscover".to_string(),
        subtitle: "Favourites you haven't heard in months".to_string(),
        icon_name: "flaccy-recent-symbolic",
        tracks,
    })
}

/// Underplayed tracks from albums you already love, in the day's order so the
/// mix and its cover hold until tomorrow.
fn crate_dig(pool: &[Track], all_counts: &HashMap<String, i64>, day: i64) -> Option<SuggestedPlaylist> {
    let mut pairs: Vec<(String, String, i64)> = Vec::new();
    let mut seen = std::collections::HashSet::new();
    for track in pool {
        let k = station::track_key(&track.title, &track.artist);
        if !seen.insert(k.clone()) {
            continue;
        }
        let count = all_counts
            .get(&k)
            .copied()
            .unwrap_or(track.play_count.max(0));
        pairs.push((track.title.clone(), track.artist.clone(), count));
    }
    let excluding = std::collections::HashSet::new();
    let tracks = station::crate_dig(pool, &pairs, &excluding, MAX_TRACKS, Some(day));
    if tracks.len() < MIN_TRACKS {
        return None;
    }
    Some(SuggestedPlaylist {
        id: "crate-dig",
        title: "Crate Dig".to_string(),
        subtitle: "Deep cuts from albums you already love".to_string(),
        icon_name: "flaccy-album-symbolic",
        tracks,
    })
}

/// One full album you own but haven't spun recently, picked in the day's order
/// so the suggestion holds for the evening on every rebuild of Home and only
/// moves on when the day does or the album stops qualifying.
///
/// It is an album of the library, songs with guests, compilations and every
/// disc included, and plays as its page does: a full album made of the songs
/// one performer has on it, or of what the other mixes' pool keeps of it, would
/// leave songs out.
fn tonights_spin(
    shelf: &Shelf,
    all_counts: &HashMap<String, i64>,
    recent_counts: &HashMap<String, i64>,
    day: i64,
) -> Option<SuggestedPlaylist> {
    let mut candidates: Vec<(&Album, f64)> = Vec::new();
    for album in &shelf.albums {
        if album.tracks.len() < MIN_ALBUM_SONGS {
            continue;
        }
        let songs: HashSet<String> = album
            .tracks
            .iter()
            .map(|track| station::track_key(&track.title, &track.artist))
            .collect();
        let played = |counts: &HashMap<String, i64>| -> i64 {
            songs.iter().filter_map(|song| counts.get(song)).sum()
        };
        if songs.len() < MIN_ALBUM_SONGS || played(recent_counts) > 0 {
            continue;
        }
        let plays = played(all_counts);
        let history_boost = if plays > 0 {
            (1.0 + plays as f64).log2()
        } else {
            0.35
        };
        candidates.push((album, history_boost * songs.len() as f64));
    }

    let ranked = day_order::ordered(
        candidates,
        day,
        |(album, _)| format!("{}\u{0}{}", album.title.to_lowercase(), album.artist.to_lowercase()),
        |(_, weight)| *weight,
    );
    let (pick, _) = ranked.into_iter().next()?;
    let subtitle = if pick.artist.is_empty() {
        "Full album night".to_string()
    } else {
        format!("Full album · {}", pick.artist)
    };
    let tracks = if shelf.each_song_once {
        crate::hygiene::each_song_once(pick).tracks
    } else {
        pick.tracks.clone()
    };
    Some(SuggestedPlaylist {
        id: "tonights-spin",
        title: pick.title.clone(),
        subtitle,
        icon_name: "flaccy-disc-symbolic",
        tracks,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn track(title: &str, artist: &str) -> Track {
        Track {
            id: 0,
            rel_path: format!("{artist}/{title}.flac"),
            title: title.to_string(),
            artist: artist.to_string(),
            album: "A".to_string(),
            album_artist: None,
            track_number: 1,
            duration: 200.0,
            codec: None,
            bit_depth: None,
            sample_rate: None,
            channels: None,
            loved: false,
            play_count: 0,
            date_added: 0,
            last_played: None,
            revision: 1,
            revised_at: None,
            file_modified_ms: None,
            disc_number: None,
            tagged: Default::default(),
        }
    }

    fn row(title: &str, artist: &str, ts: i64) -> ScrobbleRow {
        ScrobbleRow {
            title: title.to_string(),
            artist: artist.to_string(),
            album: "A".to_string(),
            timestamp_unix: ts,
            duration: 200,
        }
    }

    const NOW: i64 = 1_800_000_000;

    fn albums_of(pool: &[Track]) -> Shelf {
        let mut albums: Vec<Album> = Vec::new();
        for track in pool {
            match albums.iter_mut().find(|album| album.title == track.album) {
                Some(album) => album.tracks.push(track.clone()),
                None => albums.push(Album {
                    title: track.album.clone(),
                    artist: track.artist.clone(),
                    year: None,
                    genre: None,
                    tracks: vec![track.clone()],
                }),
            }
        }
        for album in &mut albums {
            album.tracks.sort_by_key(|track| track.track_number);
        }
        Shelf::new(album_paths(&albums), pool, true)
    }

    fn mixes(pool: &[Track], rows: &[ScrobbleRow], at: i64) -> Vec<SuggestedPlaylist> {
        build(pool, &albums_of(pool), rows, at, 0)
    }

    #[test]
    fn empty_inputs_produce_nothing() {
        assert!(mixes(&[], &[], NOW).is_empty());
        assert!(mixes(&[track("t", "a")], &[], NOW).is_empty());
    }

    #[test]
    fn heavy_rotation_uses_month_counts_when_enough() {
        let pool: Vec<Track> = (0..12)
            .map(|i| format!("t{i}"))
            .enumerate()
            .map(|(i, t)| track(&t, &format!("artist{}", i % 4)))
            .collect();
        let mut rows = Vec::new();
        for t in &pool {
            for _ in 0..2 {
                rows.push(row(&t.title, &t.artist, NOW - 86_400));
            }
        }
        let result = mixes(&pool, &rows, NOW);
        let heavy = result
            .iter()
            .find(|p| p.id == "heavy-rotation")
            .expect("heavy");
        assert_eq!(heavy.subtitle, "Your most-played this month");
        assert!(heavy.tracks.len() >= 8);
    }

    #[test]
    fn heavy_rotation_falls_back_to_all_time() {
        let pool: Vec<Track> = (0..12)
            .map(|i| format!("t{i}"))
            .enumerate()
            .map(|(i, t)| track(&t, &format!("artist{}", i % 4)))
            .collect();
        let mut rows = Vec::new();
        for t in &pool {
            rows.push(row(&t.title, &t.artist, NOW - 200 * 86_400));
        }
        let result = mixes(&pool, &rows, NOW);
        let heavy = result
            .iter()
            .find(|p| p.id == "heavy-rotation")
            .expect("heavy");
        assert_eq!(heavy.subtitle, "The songs you keep coming back to");
    }

    #[test]
    fn on_repeat_requires_eight_owned_tracks_by_top_artist() {
        let pool: Vec<Track> = (0..9)
            .map(|i| track(&format!("t{i}"), "Big Artist"))
            .collect();
        let mut rows = Vec::new();
        for t in &pool {
            rows.push(row(&t.title, &t.artist, NOW - 86_400));
        }
        let result = mixes(&pool, &rows, NOW);
        let repeat = result
            .iter()
            .find(|p| p.id == "on-repeat")
            .expect("on-repeat");
        assert_eq!(repeat.subtitle, "The best of Big Artist");
        assert_eq!(repeat.tracks.len(), 9);
    }

    #[test]
    fn rediscover_excludes_recently_played() {
        let old: Vec<Track> = (0..10)
            .map(|i| track(&format!("old{i}"), &format!("a{}", i % 3)))
            .collect();
        let fresh = track("fresh", "b");
        let mut pool = old.clone();
        pool.push(fresh.clone());
        let mut rows = Vec::new();
        for t in &old {
            for _ in 0..3 {
                rows.push(row(&t.title, &t.artist, NOW - 120 * 86_400));
            }
        }
        for _ in 0..5 {
            rows.push(row(&fresh.title, &fresh.artist, NOW - 86_400));
        }
        let result = mixes(&pool, &rows, NOW);
        let rediscover = result
            .iter()
            .find(|p| p.id == "rediscover")
            .expect("rediscover");
        assert!(rediscover.tracks.iter().all(|t| t.title != "fresh"));
        assert_eq!(rediscover.tracks.len(), 10);
    }

    fn album(name: &str, artist: &str, songs: usize) -> Vec<Track> {
        (0..songs)
            .map(|n| {
                let mut song = track(&format!("{name} {n}"), artist);
                song.album = name.to_string();
                song.track_number = n as i32 + 1;
                song.rel_path = format!("{artist}/{name}/{n}.flac");
                song
            })
            .collect()
    }

    fn shelf() -> (Vec<Track>, Vec<ScrobbleRow>) {
        let mut pool = Vec::new();
        let mut rows = Vec::new();
        for index in 0..12 {
            let songs = album(&format!("Album {index}"), &format!("Artist {index}"), 6);
            for _ in 0..6 {
                rows.push(row(&songs[0].title, &songs[0].artist, NOW - 200 * 86_400));
            }
            pool.extend(songs);
        }
        (pool, rows)
    }

    fn day_picks(pool: &[Track], rows: &[ScrobbleRow], at: i64) -> (String, Vec<String>) {
        let mixes = mixes(pool, rows, at);
        let spin = mixes.iter().find(|mix| mix.id == "tonights-spin").expect("tonight's spin");
        let dig = mixes.iter().find(|mix| mix.id == "crate-dig").expect("crate dig");
        (
            spin.title.clone(),
            dig.tracks.iter().map(|song| song.rel_path.clone()).collect(),
        )
    }

    fn song(title: &str, artist: &str, number: i32, disc: i32, album: &str) -> Track {
        Track {
            album: album.to_string(),
            track_number: number,
            disc_number: Some(disc),
            rel_path: format!("{album}/CD{disc}/{number} {title}.flac"),
            ..track(title, artist)
        }
    }

    fn whole(title: &str, artist: &str, tracks: Vec<Track>) -> Album {
        Album {
            title: title.to_string(),
            artist: artist.to_string(),
            year: None,
            genre: None,
            tracks,
        }
    }

    fn spin(pool: &[Track], album: &Album, rows: &[ScrobbleRow]) -> Option<SuggestedPlaylist> {
        let shelf = Shelf::new(album_paths(std::slice::from_ref(album)), &album.tracks, true);
        build(pool, &shelf, rows, NOW, 0)
            .into_iter()
            .find(|mix| mix.id == "tonights-spin")
    }

    /// "Full album" has to be one: songs with guests, songs another album also
    /// holds and both discs, in the album's order.
    #[test]
    fn tonights_spin_is_the_whole_album_in_its_order() {
        let shown = vec![
            song("Opener", "Pitbull", 1, 1, "Meltdown"),
            song("Timber", "Pitbull feat. Ke$ha", 2, 1, "Meltdown"),
            song("Closer", "Pitbull", 3, 1, "Meltdown"),
            song("Encore", "Pitbull ft. Ne-Yo", 1, 2, "Meltdown"),
            song("Outro", "Pitbull", 2, 2, "Meltdown"),
        ];
        let album = whole("Meltdown", "Pitbull", shown.clone());
        let rows = [row("Opener", "Pitbull", NOW - 200 * 86_400)];
        let hits = song("Timber", "Pitbull feat. Ke$ha", 1, 1, "Hits");
        let pool = [shown[4].clone(), hits, shown[0].clone()];
        let spin = spin(&pool, &album, &rows).expect("tonight's spin");
        assert_eq!((spin.title.as_str(), spin.subtitle.as_str()), ("Meltdown", "Full album · Pitbull"));
        let titles = |songs: &[Track]| songs.iter().map(|song| song.title.clone()).collect::<Vec<_>>();
        assert_eq!(titles(&spin.tracks), titles(&shown));
    }

    #[test]
    fn a_compilation_can_be_tonights_spin_until_one_of_its_songs_is_played() {
        let shown: Vec<Track> = (1..=6)
            .map(|n| song(&format!("Song {n}"), &format!("Artist {n}"), n, 1, "Now 40"))
            .collect();
        let album = whole("Now 40", "Various Artists", shown.clone());
        let mut rows = vec![row("Song 3", "Artist 3", NOW - 200 * 86_400)];
        let found = spin(&shown, &album, &rows).expect("tonight's spin");
        assert_eq!(found.tracks.len(), 6);
        assert_eq!(found.subtitle, "Full album · Various Artists");
        rows.push(row("Song 5", "Artist 5", NOW - 86_400));
        assert!(spin(&shown, &album, &rows).is_none());
    }

    /// The same three songs in the music folder and on a server are three
    /// songs, not an album of six.
    #[test]
    fn copies_of_a_song_do_not_make_an_album() {
        let songs: Vec<Track> = (1..=3)
            .flat_map(|n| {
                [
                    song(&format!("Song {n}"), "Artist", n, 1, "Single"),
                    song(&format!("Song {n}"), "Artist", n, 2, "Single"),
                ]
            })
            .collect();
        let rows = [row("Song 1", "Artist", NOW - 200 * 86_400)];
        assert!(spin(&songs, &whole("Single", "Artist", songs.clone()), &rows).is_none());
    }

    #[test]
    fn tonights_spin_and_crate_dig_hold_for_the_listening_day() {
        let (pool, rows) = shelf();
        let first = day_picks(&pool, &rows, NOW);
        for _ in 0..5 {
            assert_eq!(day_picks(&pool, &rows, NOW), first);
        }
        assert_eq!(day_picks(&pool, &rows, NOW + 20 * 3_600), first);
        let mut reversed = pool.clone();
        reversed.reverse();
        assert_eq!(day_picks(&reversed, &rows, NOW), first);
        let later: Vec<String> = (1..8)
            .map(|days| day_picks(&pool, &rows, NOW + days * 86_400).0)
            .collect();
        assert!(later.iter().any(|title| *title != first.0));
    }
}
