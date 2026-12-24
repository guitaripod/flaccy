//! Which country the person's computer is set to, for the charts and the shops
//! of theirs. It is read from the locale and goes nowhere but into the address
//! of a country's charts.

use super::edition::OTHER_COUNTRY;

/// The settings that name a country, the one a desktop sets for formats before
/// the one for its language: an English desktop in Finland has
/// `LANG=en_US.UTF-8` and `LC_MONETARY=fi_FI.UTF-8`.
const SETTINGS: [&str; 6] = ["LC_ALL", "LC_ADDRESS", "LC_TELEPHONE", "LC_MONETARY", "LC_TIME", "LANG"];

/// The country in two small letters, by the settings `value` reads.
pub fn country(value: impl Fn(&str) -> Option<String>) -> String {
    SETTINGS.iter().filter_map(|name| value(name)).find_map(|locale| territory(&locale)).unwrap_or_else(|| OTHER_COUNTRY.into())
}

/// The country of a locale's name: "fi" of "fi_FI.UTF-8" and of "sr_RS@latin".
fn territory(locale: &str) -> Option<String> {
    let after = locale.split_once('_')?.1;
    let country = after.split(['.', '@']).next()?;
    (country.len() == 2 && country.chars().all(|letter| letter.is_ascii_alphabetic())).then(|| country.to_ascii_lowercase())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn of(settings: &[(&str, &str)]) -> String {
        country(|name| settings.iter().find(|(key, _)| *key == name).map(|(_, value)| (*value).to_string()))
    }

    #[test]
    fn the_formats_say_the_country_before_the_language_does() {
        assert_eq!(of(&[("LANG", "en_US.UTF-8"), ("LC_MONETARY", "fi_FI.UTF-8")]), "fi");
        assert_eq!(of(&[("LANG", "de_AT.UTF-8")]), "at");
        assert_eq!(of(&[("LANG", "sr_RS@latin")]), "rs");
        assert_eq!(of(&[("LC_ALL", "ja_JP"), ("LANG", "en_US.UTF-8")]), "jp");
    }

    #[test]
    fn a_locale_without_a_country_leaves_the_american_shelf() {
        assert_eq!(of(&[]), "us");
        assert_eq!(of(&[("LC_ALL", "C.UTF-8"), ("LANG", "POSIX")]), "us");
        assert_eq!(of(&[("LANG", "eo")]), "us");
        assert_eq!(of(&[("LANG", "es_419.UTF-8")]), "us");
    }
}
