use crate::db::Db;
use crate::library::{Album, Library, Track};
use crate::lyrics::Lyrics;
use crate::ui::artist_page::profile;
use crate::ui::artist_page::Photo;
use flaccy_library::artist_profile::{ProfileRecord, Sources};
use flaccy_shared::artist::lookup::Outcome;
use flaccy_shared::behind_the_song::SongCreditFacts;
use flaccy_shared::song_listening::SongListening;
use std::path::PathBuf;

/// How many of the artist's records go with a profile question, the one with
/// the most songs first, so MusicBrainz can tell namesakes apart.
const PROFILE_RECORDS: usize = 5;
const PORTRAIT_SIDE: u32 = 192;

/// The artist card's facts: the person's history with the artist, the
/// library's count of them, and who they are once a profile is known.
#[derive(Clone, Debug, Default)]
pub struct ArtistNotes {
    pub name: String,
    pub plays: i64,
    pub rank: Option<usize>,
    pub first_year: Option<i32>,
    pub songs: usize,
    pub albums: usize,
    pub eyebrow: Option<String>,
    pub life_line: Option<String>,
    pub story: Option<String>,
}

impl ArtistNotes {
    pub fn has_profile(&self) -> bool {
        self.eyebrow.is_some() || self.story.is_some()
    }

    /// The profile's words folded in, when MusicBrainz found the artist.
    pub fn with_profile(mut self, record: &ProfileRecord) -> Self {
        if record.outcome != Outcome::Found {
            return self;
        }
        if let Some(found) = &record.profile {
            self.eyebrow = Some(profile::eyebrow(found)).filter(|line| !line.is_empty());
            self.life_line = profile::life_line(found, profile::today());
        }
        self.story = record
            .story
            .as_ref()
            .map(|story| story.text.trim().to_string())
            .filter(|text| !text.is_empty());
        self
    }
}

/// What the main thread knows of the song before the worker reads the rest:
/// owned copies, so the library itself never crosses threads.
pub struct Request {
    pub key: String,
    pub track: Track,
    pub artist: Option<ArtistNotes>,
    pub db_path: PathBuf,
    pub file: Option<PathBuf>,
}

/// What the worker read for one song.
pub struct Read {
    pub key: String,
    pub listening: SongListening,
    pub artist: Option<ArtistNotes>,
    pub lyrics: Option<Lyrics>,
    pub bytes: Option<i64>,
    pub portrait: Option<Photo>,
}

/// The identity a read belongs to: the file, the title and the credit, so an
/// edit from Get Info reads afresh.
pub fn key(track: &Track) -> String {
    format!(
        "{}\u{0}{}\u{0}{}",
        track.rel_path, track.title, track.artist
    )
}

/// Reads the history, the stored lyrics, the file's size, the artist's
/// stored profile and portrait. Local and quick; nothing is asked over the
/// network.
pub fn read(request: Request) -> Read {
    let db = Db::open(&request.db_path).ok();
    let track = &request.track;
    let listening = db
        .as_ref()
        .map(|db| db.song_listening(&track.title, &track.artist))
        .unwrap_or_default();
    let lyrics = db.as_ref().and_then(|db| crate::lyrics::cached(db, track));
    let bytes = request
        .file
        .as_ref()
        .and_then(|path| std::fs::metadata(path).ok())
        .map(|meta| meta.len() as i64);
    let artist = request.artist.map(|notes| {
        let history = db
            .as_ref()
            .map(|db| db.artist_listening(&notes.name))
            .unwrap_or_default();
        let notes = ArtistNotes {
            plays: history.plays,
            rank: history.rank,
            first_year: history
                .first
                .as_ref()
                .and_then(|(unix, _)| local_year(*unix)),
            ..notes
        };
        match Sources::new(profile::USER_AGENT).stored(&notes.name, None) {
            Some(record) => notes.with_profile(&record),
            None => notes,
        }
    });
    let portrait = match (&db, &artist) {
        (Some(db), Some(notes)) => {
            crate::ui::artist_page::artist_photo(db, &notes.name, PORTRAIT_SIDE)
        }
        _ => None,
    };
    Read {
        key: request.key,
        listening,
        artist,
        lyrics,
        bytes,
        portrait,
    }
}

/// Asks MusicBrainz, Wikidata and Wikipedia about the artist, kept on disk
/// while fresh.
pub fn ask_profile(artist: &str, records: &[String]) -> ProfileRecord {
    let now = chrono::Utc::now().timestamp();
    Sources::new(profile::USER_AGENT).profile(artist, None, records, now)
}

fn local_year(unix: i64) -> Option<i32> {
    use chrono::{Datelike, TimeZone};
    (unix >= flaccy_shared::home::EARLIEST_DATED)
        .then(|| chrono::Local.timestamp_opt(unix, 0).single())
        .flatten()
        .map(|date| date.year())
}

/// The album the song belongs to: the release with its title holding its file.
pub fn album_of<'a>(library: &'a Library, track: &Track) -> Option<&'a Album> {
    let holds = |album: &&Album| {
        album
            .tracks
            .iter()
            .any(|song| song.rel_path == track.rel_path)
    };
    library
        .albums
        .iter()
        .filter(|album| album.title == track.album)
        .find(holds)
        .or_else(|| library.albums.iter().find(holds))
}

/// The artist card's library side: how many songs and albums carry the name.
pub fn artist_shelf(library: &Library, artist: &str) -> Option<ArtistNotes> {
    let name = artist.trim();
    if name.is_empty() {
        return None;
    }
    let key = crate::hygiene::artist_key(name);
    let entry = library
        .artists
        .iter()
        .find(|entry| crate::hygiene::artist_key(&entry.name) == key);
    Some(ArtistNotes {
        name: name.to_string(),
        songs: entry.map_or(0, |entry| entry.track_count),
        albums: entry.map_or(0, |entry| entry.album_count),
        ..ArtistNotes::default()
    })
}

/// The artist's own records, the one with the most songs first, for telling
/// namesakes apart.
pub fn records(library: &Library, artist: &str) -> Vec<String> {
    let key = crate::hygiene::artist_key(artist);
    let mut credited: Vec<&Album> = library
        .albums
        .iter()
        .filter(|album| crate::hygiene::artist_key(&album.artist) == key)
        .collect();
    credited.sort_by_key(|album| std::cmp::Reverse(album.tracks.len()));
    credited
        .into_iter()
        .take(PROFILE_RECORDS)
        .map(|album| album.title.clone())
        .collect()
}

/// Everything the Credits card may say, as the Apple clients gather it: the
/// track count on its own disc, the disc count only on a multi-disc release,
/// the year's first four digits.
pub fn credit_facts(
    track: &Track,
    album: Option<&Album>,
    bytes: Option<i64>,
    server: Option<String>,
) -> SongCreditFacts {
    let place = album
        .map(|album| disc_place(track, album))
        .unwrap_or_default();
    SongCreditFacts {
        artist: track.artist.clone(),
        album: track.album.clone(),
        album_artist: track.album_artist.clone(),
        track_number: track.track_number as i64,
        track_count: place.songs,
        disc_number: place.disc.or(track.disc_number.map(i64::from)),
        disc_count: place.discs,
        year: album
            .and_then(|album| album.year.as_deref())
            .and_then(|year| year.get(..4).unwrap_or(year).parse().ok()),
        genre: album.and_then(|album| album.genre.clone()),
        codec: track.codec.clone(),
        bit_depth: track.bit_depth.map(i64::from),
        sample_rate: track.sample_rate.map(i64::from),
        channels: track.channels.map(i64::from),
        bytes,
        seconds: track.duration.round() as i64,
        server,
    }
}

#[derive(Default)]
struct DiscPlace {
    songs: Option<i64>,
    disc: Option<i64>,
    discs: Option<i64>,
}

/// Where the song sits on its release, with discs read the way the album
/// page reads them: from Get Info or the server, else from the file's path. A
/// vinyl side counts its own songs but names no disc.
fn disc_place(track: &Track, album: &Album) -> DiscPlace {
    let Some(sections) = crate::library::disc_sections(&album.tracks) else {
        return DiscPlace {
            songs: Some(album.tracks.len() as i64),
            ..DiscPlace::default()
        };
    };
    let disc_number = |label: &str| {
        label
            .strip_prefix("Disc ")
            .and_then(|disc| disc.parse::<i64>().ok())
    };
    let section = sections.iter().find(|section| {
        section
            .tracks
            .iter()
            .any(|song| song.rel_path == track.rel_path)
    });
    DiscPlace {
        songs: section.map(|section| section.tracks.len() as i64),
        disc: section.and_then(|section| disc_number(&section.label)),
        discs: sections
            .iter()
            .filter_map(|section| disc_number(&section.label))
            .max(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn song(path: &str, number: i32, disc: Option<i32>) -> Track {
        Track {
            id: 0,
            rel_path: format!("Meridian Wolde/Parallax Hours/{path}.flac"),
            title: path.rsplit('/').next().unwrap_or(path).to_string(),
            artist: "Meridian Wolde".to_string(),
            album: "Parallax Hours".to_string(),
            album_artist: None,
            track_number: number,
            duration: 371.4,
            codec: Some("FLAC".to_string()),
            bit_depth: Some(24),
            sample_rate: Some(96_000),
            channels: Some(2),
            loved: false,
            play_count: 0,
            date_added: 0,
            last_played: None,
            revision: 1,
            revised_at: None,
            file_modified_ms: None,
            disc_number: disc,
        }
    }

    fn album(tracks: Vec<Track>) -> Album {
        Album {
            title: "Parallax Hours".to_string(),
            artist: "Meridian Wolde".to_string(),
            year: Some("2023-04-11".to_string()),
            genre: Some("Progressive".to_string()),
            tracks,
        }
    }

    #[test]
    fn credits_count_the_songs_on_the_song_s_own_disc() {
        let release = album(vec![
            song("CD1/01 One", 1, None),
            song("CD1/02 Two", 2, None),
            song("CD2/01 Three", 1, None),
        ]);
        let facts = credit_facts(&release.tracks[2], Some(&release), Some(61_000_000), None);
        assert_eq!(facts.track_count, Some(1));
        assert_eq!(facts.disc_number, Some(2));
        assert_eq!(facts.disc_count, Some(2));
        assert_eq!(facts.year, Some(2023));
        assert_eq!(facts.genre.as_deref(), Some("Progressive"));
        assert_eq!(facts.seconds, 371);
        assert_eq!(facts.bytes, Some(61_000_000));
    }

    #[test]
    fn a_single_disc_release_names_no_disc_count() {
        let release = album(vec![song("01 One", 1, None), song("02 Two", 2, None)]);
        let facts = credit_facts(
            &release.tracks[0],
            Some(&release),
            None,
            Some("arch".into()),
        );
        assert_eq!(facts.track_count, Some(2));
        assert_eq!(facts.disc_count, None);
        assert_eq!(facts.server.as_deref(), Some("arch"));
    }

    #[test]
    fn a_disc_set_in_get_info_wins_over_the_path() {
        let release = album(vec![song("01 One", 1, Some(1)), song("02 Two", 1, Some(3))]);
        let facts = credit_facts(&release.tracks[1], Some(&release), None, None);
        assert_eq!(facts.disc_number, Some(3));
        assert_eq!(facts.disc_count, Some(3));
        assert_eq!(facts.track_count, Some(1));
    }

    #[test]
    fn a_vinyl_side_counts_its_songs_but_names_no_disc() {
        let release = album(vec![
            song("a1 One", 1, None),
            song("a2 Two", 2, None),
            song("b1 Three", 1, None),
        ]);
        let facts = credit_facts(&release.tracks[1], Some(&release), None, None);
        assert_eq!(facts.track_count, Some(2));
        assert_eq!(facts.disc_number, None);
        assert_eq!(facts.disc_count, None);
    }

    #[test]
    fn a_song_outside_any_album_still_has_credits() {
        let facts = credit_facts(&song("Lone", 0, None), None, None, None);
        assert_eq!(facts.track_count, None);
        assert_eq!(facts.year, None);
        let lines = flaccy_shared::behind_the_song::credits(&facts);
        assert!(lines
            .iter()
            .any(|line| line.role == flaccy_shared::behind_the_song::CreditRole::File));
    }
}
