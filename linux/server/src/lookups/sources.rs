//! Where the lookups ask: MusicBrainz, the Cover Art Archive and Deezer for
//! albums and artists, LRCLIB for lyrics. Behind a trait so a test can stand
//! in for the internet.

use std::sync::Arc;

use flaccy_library::album_lookup::Sources;
use flaccy_library::lrclib::{Lrclib, Remote, SongQuery};
use flaccy_library::pacing::LRCLIB;
use flaccy_shared::enrichment_job::Attempt;

/// What the sources found for one album. Every field is only what they
/// answered; keeping what the files already say is the caller's.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct AlbumAnswer {
    pub year: Option<String>,
    pub genre: Option<String>,
    pub mbid: Option<String>,
    pub cover: Option<Vec<u8>>,
    pub attempt: Attempt,
}

/// What the sources found for one artist.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ArtistAnswer {
    pub photo: Option<ArtistPhoto>,
    pub attempt: Attempt,
}

/// A photo of an artist and where it came from.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ArtistPhoto {
    pub url: String,
    pub data: Vec<u8>,
}

/// The internet as the lookups see it. Calls block; run them off the runtime.
pub trait LookupSources: Send + Sync {
    /// The year, genre and MusicBrainz id of `title` by `artist`, and a cover
    /// when `want_cover`.
    fn album(&self, artist: &str, title: &str, want_cover: bool) -> AlbumAnswer;
    /// A photo of the artist named `name`.
    fn artist(&self, name: &str) -> ArtistAnswer;
    /// The lyrics of `song`.
    fn lyrics(&self, song: &SongQuery) -> Remote;
}

/// The sources a running server asks.
#[derive(Clone)]
pub struct SourcesHandle(pub Arc<dyn LookupSources>);

impl std::fmt::Debug for SourcesHandle {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str("SourcesHandle")
    }
}

impl SourcesHandle {
    /// The public sources, asked as this server.
    pub fn public() -> Self {
        Self(Arc::new(PublicSources::new()))
    }
}

/// MusicBrainz, the Cover Art Archive, Deezer and LRCLIB.
pub struct PublicSources {
    albums: Sources,
    lyrics: Lrclib,
}

impl PublicSources {
    pub fn new() -> Self {
        let agent = format!("flaccy-server/{} (https://github.com/guitaripod/flaccy)", crate::VERSION);
        Self {
            albums: Sources::new(&agent),
            lyrics: Lrclib::new(agent, &LRCLIB),
        }
    }
}

impl Default for PublicSources {
    fn default() -> Self {
        Self::new()
    }
}

impl LookupSources for PublicSources {
    fn album(&self, artist: &str, title: &str, want_cover: bool) -> AlbumAnswer {
        let mut answer = AlbumAnswer::default();
        let mut artist_names = Vec::new();
        if let Some(release) = answer.attempt.hear(self.albums.musicbrainz_release(artist, title)) {
            if want_cover {
                answer.cover = self.albums.release_cover(&release, &mut answer.attempt);
            }
            answer.year = release.year;
            answer.genre = release.genre;
            answer.mbid = Some(release.id);
            artist_names = release.artist_names;
        }
        if want_cover && answer.cover.is_none() {
            answer.cover = answer.attempt.hear(self.albums.deezer_album_cover(artist, title, &artist_names));
        }
        answer
    }

    fn artist(&self, name: &str) -> ArtistAnswer {
        let mut answer = ArtistAnswer::default();
        if let Some(url) = answer.attempt.hear(self.albums.deezer_artist_image(name)) {
            let data = answer.attempt.hear(self.albums.download(&url).map(Some));
            answer.photo = data.map(|data| ArtistPhoto { url, data });
        }
        answer
    }

    fn lyrics(&self, song: &SongQuery) -> Remote {
        self.lyrics.lookup(song)
    }
}
