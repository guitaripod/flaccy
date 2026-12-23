//! The figures of a library's first run. Mirrors `Library+DebutSummary.swift`.

use crate::db::Db;
use crate::hygiene::is_lossless;
use crate::library::Library;
use flaccy_shared::library_debut::DebutSummary;

/// The figures as they stand right now, read from the library and what is kept
/// about its albums, so counted at the end of the first run they hold every
/// cover and year the job fetched, not just what the scan found in the tags.
/// Bitrate is derived from the PCM shape the tags actually carry, averaged over
/// the songs that declare one; Linux never calls Groq, so `ai_cleaned_tracks` is
/// always zero here.
pub fn summary(library: &Library, db: &Db) -> DebutSummary {
    let bitrates: Vec<u64> = library
        .tracks
        .iter()
        .filter_map(|track| Some(track.bit_depth? as u64 * track.sample_rate? as u64 * track.channels? as u64 / 1000))
        .collect();
    DebutSummary {
        track_count: library.tracks.len(),
        album_count: library.albums.len(),
        artist_count: library.artists.len(),
        covers_resolved: library.albums.iter().filter(|album| db.has_album_cover(&album.title, &album.artist)).count(),
        albums_dated: library.albums.iter().filter(|album| album.year.is_some()).count(),
        ai_cleaned_tracks: 0,
        lossless_track_count: library.tracks.iter().filter(|track| is_lossless(track.codec.as_deref())).count(),
        average_bitrate: bitrates.iter().sum::<u64>().checked_div(bitrates.len() as u64).unwrap_or(0) as usize,
        total_duration_seconds: library.tracks.iter().map(|track| track.duration).sum(),
        completed_at: chrono::Utc::now(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::db::NewTrack;
    use crate::fingerprint::fixtures::TempDir;
    use flaccy_shared::song_details::SongDetails;

    fn song(path: &str, artist: &str, album: &str, credit: Option<&str>, year: Option<&str>) -> NewTrack {
        NewTrack {
            rel_path: path.into(),
            title: path.into(),
            artist: artist.into(),
            album: album.into(),
            album_artist: credit.map(str::to_string),
            track_number: 1,
            duration: 60.0,
            codec: Some("FLAC".into()),
            bit_depth: Some(16),
            sample_rate: Some(44_100),
            channels: Some(2),
            artwork: None,
            signature: None,
            fingerprint: None,
            tagged: SongDetails { year: year.map(str::to_string), genre: None },
        }
    }

    /// One album dated by its songs, one by a lookup, one whose year was cleared,
    /// and what an earlier look-up of a performer left behind.
    #[test]
    fn covers_and_years_are_counted_by_album() {
        let dir = TempDir::new("library-debut");
        let db = Db::open(&dir.path().join("library.sqlite")).expect("library");
        for track in [
            song("Score/1.flac", "Ada", "Score", Some("Various Artists"), Some("1999")),
            song("Score/2.flac", "Bo", "Score", Some("Various Artists"), Some("1999")),
            song("Tide/1.flac", "Band", "Tide", None, None),
            NewTrack { codec: Some("MP3".into()), bit_depth: None, ..song("Reef/1.mp3", "Band", "Reef", None, Some("1959")) },
        ] {
            db.insert_track(&track).expect("insert");
        }
        for (title, artist) in [("Score", "Various Artists"), ("Score", "Ada"), ("Score", "Bo"), ("Gone", "Cy")] {
            db.apply_album_enrichment(title, artist, Some("2007"), None, None, Some(&[1]), None).expect("a lookup");
        }
        db.apply_album_enrichment("Tide", "Band", Some("1973"), None, None, None, None).expect("a lookup");
        let reef = db.fetch_all_tracks().into_iter().find(|track| track.album == "Reef").expect("the song").id;
        db.set_album_details(&[reef], "Reef", "Band", Some(None), None).expect("cleared");

        let figures = summary(&crate::library::load(&db, false), &db);
        assert_eq!((figures.album_count, figures.covers_resolved, figures.albums_dated), (3, 1, 2));
        assert_eq!((figures.track_count, figures.lossless_track_count, figures.average_bitrate), (4, 3, 1411));
        assert_eq!(figures.total_duration_seconds, 240.0);
    }
}
