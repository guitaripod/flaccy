//! The catalogue as it stands today: the day's feed and a country's charts laid
//! over it, ready to be asked. Mirrors `DiscoverEdition` and the reading half
//! of `DiscoverStore` of the Apple clients.

use flaccy_shared::discover::catalog::Catalog;
use flaccy_shared::discover::world::World;

use super::files::{Failure, File, Files};
use super::KEYS;

/// The country whose charts stand in for one Apple keeps none of.
pub const OTHER_COUNTRY: &str = "us";

pub struct Edition {
    pub world: World,
    /// Whether the catalogue itself is in it, and not the day's feed alone.
    pub is_whole: bool,
    /// The country its charts are of, in two letters.
    pub country: String,
}

impl Edition {
    /// The day its newest part was made, "2026-12-23".
    pub fn date(&self) -> &str {
        &self.world.catalog.date
    }

    /// Reads an edition from the files kept, when there is a catalogue or a
    /// feed among them.
    pub fn kept(files: &Files, country: &str) -> Option<Self> {
        let catalog = read(files, &File::Catalog);
        let feed = read(files, &File::Feed);
        let is_whole = catalog.is_some();
        let date = feed.as_ref().map(|feed| feed.date.clone()).unwrap_or_default();
        let mut whole = match (catalog, feed) {
            (Some(mut catalog), feed) => {
                if let Some(feed) = feed {
                    catalog.merge(feed);
                }
                catalog
            }
            (None, feed) => feed?,
        };
        let mut charts_are_of = country;
        if let Some(charts) = read(files, &File::Charts(country.into())) {
            whole.merge(charts);
        } else if let Some(charts) = read(files, &File::Charts(OTHER_COUNTRY.into())) {
            whole.merge(charts);
            charts_are_of = OTHER_COUNTRY;
        }
        if date > whole.date {
            whole.date = date;
        }
        Some(Self { world: World::new(whole, KEYS), is_whole, country: charts_are_of.into() })
    }
}

/// One file read as a catalogue. One that cannot be read is let go of, to be
/// fetched anew.
fn read(files: &Files, file: &File) -> Option<Catalog> {
    let body = files.kept(file)?;
    let catalog = std::str::from_utf8(&body).ok().and_then(Catalog::decoded);
    if catalog.is_none() {
        files.forget(file);
    }
    catalog
}

/// Brings what is kept up to date and hands over every edition worth showing on
/// the way: the feed alone while the whole catalogue is still coming down, and
/// the whole one once it is here. `is_whole` says whether a whole one is on
/// screen already. Answers why the server could not be read, if it could not.
pub fn renew(files: &Files, country: &str, is_whole: bool, mut take: impl FnMut(Edition)) -> Option<Failure> {
    std::thread::scope(|scope| {
        let whole = scope.spawn(|| files.renewed(&File::Catalog));
        let ranked = scope.spawn(|| renewed_charts(files, country));
        let feed = files.renewed(&File::Feed);
        let has_news = ranked.join().unwrap_or(false) || matches!(feed, Ok(Some(_)));
        let mut is_whole = is_whole;
        if has_news && !is_whole {
            if let Some(edition) = Edition::kept(files, country) {
                is_whole = edition.is_whole;
                take(edition);
            }
        }
        let catalog = whole.join().unwrap_or(Err(Failure::Unreachable));
        if matches!(catalog, Ok(Some(_))) || (has_news && is_whole) {
            Edition::kept(files, country).into_iter().for_each(&mut take);
        }
        catalog.err().or(feed.err())
    })
}

/// Whether there are newer charts of the country's own, or of another when
/// Apple keeps none of it.
fn renewed_charts(files: &Files, country: &str) -> bool {
    let own = File::Charts(country.into());
    match files.renewed(&own) {
        Ok(Some(_)) => true,
        Ok(None) if country != OTHER_COUNTRY && files.kept(&own).is_none() => matches!(files.renewed(&File::Charts(OTHER_COUNTRY.into())), Ok(Some(_))),
        Ok(None) | Err(_) => false,
    }
}

#[cfg(test)]
mod tests {
    use super::super::files::tests::{Server, TempFolder};
    use super::*;
    use flaccy_shared::discover::album::{Album, Artist};
    use flaccy_shared::discover::catalog::Placed;

    fn catalog(date: &str, albums: &[&str]) -> Catalog {
        Catalog {
            date: date.into(),
            artists: vec![Artist { id: "nova".into(), name: "Nova Lane".into(), ..Artist::default() }],
            albums: albums.iter().map(|id| Album { id: (*id).into(), title: (*id).into(), credit: "Nova Lane".into(), artists: vec![0], ..Album::default() }).collect(),
            ..Catalog::default()
        }
    }

    fn ranked(list: &str, album: &str) -> Catalog {
        let mut ranked = catalog("2026-12-24", &[album]);
        ranked.lists.insert(list.into(), vec![Placed { album: 0, was: 0 }]);
        ranked
    }

    fn put(server: &Server, path: &str, tag: &str, catalog: &Catalog) {
        server.put(path, tag, catalog.encoded());
    }

    fn renewed(files: &Files, country: &str, is_whole: bool) -> (Vec<(bool, usize, String, String)>, Option<Failure>) {
        let mut taken = Vec::new();
        let failure = renew(files, country, is_whole, |edition| {
            taken.push((edition.is_whole, edition.world.catalog.albums.len(), edition.country.clone(), edition.date().to_string()));
        });
        (taken, failure)
    }

    #[test]
    fn the_feed_and_the_charts_lie_over_the_catalogue() {
        let (server, folder) = (Server::start(), TempFolder::new());
        let files = folder.files(&server.address);
        put(&server, "catalog", "c1", &catalog("2026-12-20", &["Q1", "Q2"]));
        put(&server, "feed", "f1", &ranked("trending", "Q3"));
        put(&server, "charts/fi", "h1", &ranked("sales", "Q4"));
        assert!(Edition::kept(&files, "fi").is_none());
        let (taken, failure) = renewed(&files, "fi", false);
        assert_eq!(taken.last(), Some(&(true, 4, "fi".to_string(), "2026-12-24".to_string())));
        assert_eq!(failure, None);
        assert!(renewed(&files, "fi", true).0.is_empty(), "nothing new, nothing to show");
        put(&server, "feed", "f2", &ranked("trending", "Q5"));
        assert_eq!(renewed(&files, "fi", true).0.len(), 1);
    }

    #[test]
    fn a_country_without_charts_has_the_american_ones() {
        let (server, folder) = (Server::start(), TempFolder::new());
        let files = folder.files(&server.address);
        put(&server, "feed", "f1", &catalog("2026-12-24", &["Q1"]));
        put(&server, "charts/us", "u1", &ranked("sales", "Q2"));
        let (taken, failure) = renewed(&files, "va", false);
        assert_eq!((taken, failure), (vec![(false, 2, "us".to_string(), "2026-12-24".to_string())], None));
    }

    #[test]
    fn without_a_connection_what_is_kept_still_stands() {
        let (server, folder) = (Server::start(), TempFolder::new());
        put(&server, "catalog", "c1", &catalog("2026-12-20", &["Q1"]));
        renewed(&folder.files(&server.address), "fi", false);
        let files = folder.files("http://127.0.0.1:1");
        assert_eq!(Edition::kept(&files, "fi").map(|edition| edition.world.catalog.albums.len()), Some(1));
        assert_eq!(renewed(&files, "fi", true), (vec![], Some(Failure::Unreachable)));
    }

    #[test]
    fn a_file_that_cannot_be_read_is_fetched_anew() {
        let (server, folder) = (Server::start(), TempFolder::new());
        let files = folder.files(&server.address);
        server.put("catalog", "c1", "<html>a page from the wifi</html>");
        assert!(renewed(&files, "fi", false).0.is_empty());
        put(&server, "catalog", "c1", &catalog("2026-12-20", &["Q1"]));
        assert_eq!(renewed(&files, "fi", false).0.len(), 1);
    }
}
