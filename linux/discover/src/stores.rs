//! Which store an address on a MusicBrainz release belongs to, kept to pages
//! that sell or give the files, the disc or the record of that very album.

/// The stores Get It knows, as the key each has in `flaccy_shared::discover::stores`.
const STORES: &[(&str, &str)] = &[
    ("bandcamp.com/album/", "bandcamp"),
    ("qobuz.com/", "qobuz"),
    ("bleep.com/release/", "bleep"),
    ("boomkat.com/products/", "boomkat"),
    ("7digital.com/", "7digital"),
    ("hdtracks.com/", "hdtracks"),
    ("prestomusic.com/", "presto"),
    ("prostudiomasters.com/", "prostudio"),
    ("nativedsd.com/", "nativedsd"),
    ("highresaudio.com/", "highresaudio"),
    ("ototoy.jp/", "ototoy"),
    ("mora.jp/package/", "mora"),
    ("beatport.com/release/", "beatport"),
    ("junodownload.com/products/", "juno"),
    ("archive.org/details/", "archive"),
];

/// The store an address belongs to.
pub fn of(url: &str) -> Option<&'static str> {
    let path = url.split("://").nth(1)?;
    STORES.iter().find(|(part, _)| path.contains(part)).map(|(_, store)| *store).filter(|store| match *store {
        "qobuz" => path.contains("/album/") || path.contains("open.qobuz.com"),
        "hdtracks" => path.contains("album"),
        _ => true,
    })
}

/// The id of an album in Apple's stores, from any shape of its address.
pub fn apple_album(url: &str) -> Option<u64> {
    let path = url.split("://").nth(1)?;
    let host = path.split('/').next()?;
    if !matches!(host, "itunes.apple.com" | "music.apple.com" | "geo.itunes.apple.com" | "geo.music.apple.com") || !path.contains("/album/") {
        return None;
    }
    path.split(['?', '#']).next()?.rsplit('/').next()?.trim_start_matches("id").parse().ok()
}

/// An address on https, without what tracks a visit.
pub fn tidy(url: &str) -> String {
    let url = url.replacen("http://", "https://", 1);
    url.split('?').next().unwrap_or(&url).to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn album_pages_only() {
        assert_eq!(of("https://radiohead.bandcamp.com/album/in-rainbows"), Some("bandcamp"));
        assert_eq!(of("https://radiohead.bandcamp.com/"), None);
        assert_eq!(of("https://www.qobuz.com/us-en/album/x/0634904032432"), Some("qobuz"));
        assert_eq!(of("https://www.qobuz.com/us-en/interpreter/x"), None);
        assert_eq!(of("https://open.spotify.com/album/x"), None);
    }

    #[test]
    fn apple_ids_from_every_shape() {
        for url in [
            "https://music.apple.com/us/album/1109714933",
            "https://itunes.apple.com/gb/album/in-rainbows/id1109714933?uo=4",
            "https://music.apple.com/us/album/in-rainbows/1109714933",
        ] {
            assert_eq!(apple_album(url), Some(1109714933), "{url}");
        }
        assert_eq!(apple_album("https://music.apple.com/us/artist/657515"), None);
        assert_eq!(tidy("http://a.example/b?utm=1"), "https://a.example/b");
    }
}
