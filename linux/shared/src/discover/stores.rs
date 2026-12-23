//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Discover/DiscoverStores.swift`.
//!
//! Where an album can be had: the stores that sell its files first, the ones
//! whose own page of it is known opening that page and the rest a search for
//! it, and records and discs last. Flaccy names no price and takes no part in
//! the sale.

use super::details::StorePage;

/// What a store gives.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Gives {
    Lossless,
    Compressed,
    /// Free and lossless, as the Internet Archive has them.
    Free,
    Discs,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Store {
    pub key: &'static str,
    pub name: &'static str,
    pub gives: Gives,
    /// The address of a search there, the words following it. Empty for one
    /// that is only named when it has the album.
    search: &'static str,
}

const STORES: [Store; 17] = [
    Store { key: "bandcamp", name: "Bandcamp", gives: Gives::Lossless, search: "https://bandcamp.com/search?item_type=a&q=" },
    Store { key: "qobuz", name: "Qobuz", gives: Gives::Lossless, search: "https://www.qobuz.com/search?q=" },
    Store { key: "apple", name: "iTunes Store", gives: Gives::Compressed, search: "" },
    Store { key: "7digital", name: "7digital", gives: Gives::Lossless, search: "" },
    Store { key: "hdtracks", name: "HDtracks", gives: Gives::Lossless, search: "" },
    Store { key: "prostudio", name: "ProStudioMasters", gives: Gives::Lossless, search: "" },
    Store { key: "highresaudio", name: "HIGHRESAUDIO", gives: Gives::Lossless, search: "" },
    Store { key: "bleep", name: "Bleep", gives: Gives::Lossless, search: "" },
    Store { key: "boomkat", name: "Boomkat", gives: Gives::Lossless, search: "" },
    Store { key: "beatport", name: "Beatport", gives: Gives::Lossless, search: "" },
    Store { key: "juno", name: "Juno Download", gives: Gives::Lossless, search: "" },
    Store { key: "presto", name: "Presto Music", gives: Gives::Lossless, search: "" },
    Store { key: "nativedsd", name: "NativeDSD", gives: Gives::Lossless, search: "" },
    Store { key: "ototoy", name: "OTOTOY", gives: Gives::Lossless, search: "" },
    Store { key: "mora", name: "mora", gives: Gives::Lossless, search: "" },
    Store { key: "archive", name: "Internet Archive", gives: Gives::Free, search: "" },
    Store { key: "discogs", name: "Discogs", gives: Gives::Discs, search: "https://www.discogs.com/search/?type=master&q=" },
];

/// A line of the Get It sheet.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Offer {
    pub store: Store,
    pub url: String,
    /// Whether the address is the album's own page and not a search for it.
    pub is_exact: bool,
}

/// The places to get an album, in the order they are shown: those that have a
/// page for it before those that are searched, files before discs. `apple` is
/// its id in Apple's stores and `country` the person's own, in two letters.
pub fn offers(title: &str, credit: &str, apple: u64, country: &str, pages: &[StorePage]) -> Vec<Offer> {
    let words = encoded(&format!("{credit} {title}"));
    let mut found: Vec<Offer> = STORES
        .iter()
        .filter_map(|store| {
            let page = pages.iter().find(|page| page.store == store.key).map(|page| page.url.clone());
            let page = page.or_else(|| (store.key == "apple" && apple > 0).then(|| format!("https://geo.itunes.apple.com/{}/album/id{apple}?app=itunes", if country.is_empty() { "us" } else { country }.to_lowercase())));
            match page {
                Some(url) => Some(Offer { store: *store, url, is_exact: true }),
                None if store.search.is_empty() => None,
                None => Some(Offer { store: *store, url: format!("{}{words}", store.search), is_exact: false }),
            }
        })
        .collect();
    found.sort_by_key(|offer| (offer.store.gives == Gives::Discs, !offer.is_exact));
    found
}

/// Words as an address carries them.
pub(super) fn encoded(words: &str) -> String {
    words.bytes().map(|b| if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') { char::from(b).to_string() } else { format!("%{b:02X}") }).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn o1_pages_come_before_searches_and_discs_last() {
        let pages = [
            StorePage { store: "discogs".into(), url: "https://www.discogs.com/master/21501".into() },
            StorePage { store: "bleep".into(), url: "https://bleep.com/release/1".into() },
            StorePage { store: "qobuz".into(), url: "https://www.qobuz.com/album/1".into() },
            StorePage { store: "from the future".into(), url: "https://example.com".into() },
        ];
        let found = offers("In Rainbows", "Radiohead", 1109714933, "FI", &pages);
        assert_eq!(found.iter().map(|offer| (offer.store.key, offer.is_exact)).collect::<Vec<_>>(), [("qobuz", true), ("apple", true), ("bleep", true), ("bandcamp", false), ("discogs", true)]);
        assert_eq!(found[1].url, "https://geo.itunes.apple.com/fi/album/id1109714933?app=itunes");
        assert_eq!(found[3].url, "https://bandcamp.com/search?item_type=a&q=Radiohead%20In%20Rainbows");
    }

    #[test]
    fn o2_an_album_nobody_names_is_searched_for() {
        let found = offers("Homogenic", "Bj\u{f6}rk", 0, "", &[]);
        assert_eq!(found.iter().map(|offer| offer.store.key).collect::<Vec<_>>(), ["bandcamp", "qobuz", "discogs"]);
        assert_eq!(found[1].url, "https://www.qobuz.com/search?q=Bj%C3%B6rk%20Homogenic");
    }
}
