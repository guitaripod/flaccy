//! Where the lookups ask: MusicBrainz, the Cover Art Archive and Deezer for
//! albums and artists, LRCLIB for lyrics. Behind a trait so a test can stand
//! in for the internet.

use std::sync::Arc;

use flaccy_library::album_lookup::Sources;
use flaccy_library::lrclib::{Lrclib, Remote, SongQuery};
use flaccy_library::pacing::LRCLIB;
use flaccy_shared::enrichment_job::Failure;

/// What the sources found for one album. Every field is only what they
/// answered; keeping what the files already say is the caller's.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct AlbumAnswer {
    pub year: Option<String>,
    pub genre: Option<String>,
    pub mbid: Option<String>,
    pub cover: Option<Vec<u8>>,
    pub failures: Vec<Failure>,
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
    /// A photo of the artist named `name`, `Ok(None)` when no source has one.
    fn artist_photo(&self, name: &str) -> Result<Option<ArtistPhoto>, Failure>;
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
        match self.albums.musicbrainz_release(artist, title) {
            Ok(Some(release)) => {
                if want_cover {
                    let candidates = release
                        .release_group_id
                        .iter()
                        .map(|group| ("release-group", group.as_str()))
                        .chain(std::iter::once(("release", release.id.as_str())));
                    for (entity, id) in candidates {
                        match self.albums.cover_art_archive(entity, id) {
                            Ok(data) => {
                                answer.cover = Some(data);
                                break;
                            }
                            Err(failure) => answer.failures.push(failure),
                        }
                    }
                }
                answer.year = release.year;
                answer.genre = release.genre;
                answer.mbid = Some(release.id);
            }
            Ok(None) => {}
            Err(failure) => answer.failures.push(failure),
        }
        if want_cover && answer.cover.is_none() {
            match self.albums.deezer_album_cover(artist, title) {
                Ok(cover) => answer.cover = cover,
                Err(failure) => answer.failures.push(failure),
            }
        }
        answer
    }

    fn artist_photo(&self, name: &str) -> Result<Option<ArtistPhoto>, Failure> {
        let Some(url) = self.albums.deezer_artist_image(name)? else {
            return Ok(None);
        };
        let data = self.albums.download(&url)?;
        Ok(Some(ArtistPhoto { url, data }))
    }

    fn lyrics(&self, song: &SongQuery) -> Remote {
        self.lyrics.lookup(song)
    }
}
