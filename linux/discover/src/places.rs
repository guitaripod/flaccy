//! The countries an album article names, in the words its chart and
//! certification templates and tables use, as ISO 3166 codes.

/// Country codes in the order their markets are shown: the biggest first.
const BY_MARKET: &[&str] = &[
    "US", "GB", "JP", "DE", "FR", "KR", "CA", "AU", "BR", "IT", "NL", "ES", "SE", "MX", "BE", "CH", "NO", "DK", "PL", "FI", "AT", "IE", "NZ",
    "PT", "AR", "ZA", "IN", "GR", "HU", "CZ", "TW", "CL", "CO", "IS", "HR", "SK", "RO", "RU", "TR", "IL", "SG", "MY", "TH", "ID", "PH", "HK",
    "CN", "UY", "PY", "PE", "LT", "LV", "EE", "BG", "SI", "UA", "NG",
];

/// Where a country stands among the markets, unlisted ones last.
pub fn market_rank(code: &str) -> usize {
    BY_MARKET.iter().position(|known| *known == code).unwrap_or(BY_MARKET.len())
}

/// The regions `{{Album chart}}` knows that are a country's main album chart.
/// Genre, sales-only and independent charts are not, and give nothing.
pub fn of_chart_template(region: &str) -> Option<&'static str> {
    let key: String = region.to_lowercase().chars().filter(|c| c.is_alphanumeric()).collect();
    Some(match key.as_str() {
        "billboard200" | "us" | "unitedstates" => "US",
        "uk" | "uk2" | "unitedkingdom" => "GB",
        "oricon" | "japan" | "oriconcombined" | "billboardjapanhot" | "billboardjapan" => "JP",
        "germany" | "germany2" | "germany3" | "germany4" => "DE",
        "france" | "france2" | "francesnep" => "FR",
        "southkorea" | "circle" | "gaon" | "korea" => "KR",
        "billboardcanada" | "canada" | "canadaalbums" => "CA",
        "australia" | "australia2" | "aria" => "AU",
        "brazil" => "BR",
        "italy" => "IT",
        "netherlands" | "dutch" => "NL",
        "spain" => "ES",
        "sweden" => "SE",
        "mexico" => "MX",
        "flanders" | "wallonia" | "belgium" => "BE",
        "switzerland" => "CH",
        "norway" => "NO",
        "denmark" => "DK",
        "poland" => "PL",
        "finland" => "FI",
        "austria" => "AT",
        "ireland" | "ireland2" | "ireland3" => "IE",
        "newzealand" => "NZ",
        "portugal" => "PT",
        "argentina" => "AR",
        "greece" => "GR",
        "hungary" => "HU",
        "czech" | "czechrepublic" | "czechrepublic2" => "CZ",
        "croatia" | "croatia2" => "HR",
        "slovakia" | "slovakia2" => "SK",
        "iceland" => "IS",
        "taiwan" => "TW",
        "lithuania" => "LT",
        "latvia" => "LV",
        _ => return None,
    })
}

/// The country a chart is of from its name in a table: "UK Albums (OCC)",
/// "US Billboard 200", "Australian Albums (ARIA)". A country's genre and
/// catalogue charts are not its main one and give nothing.
pub fn of_chart_name(name: &str) -> Option<&'static str> {
    let name = name.to_lowercase();
    const SMALL: &[&str] = &[
        "r&b", "hip-hop", "hip hop", "rock", "country", "jazz", "dance", "electronic", "independent", "indie", "folk", "christian", "classical",
        "soundtrack", "catalog", "catalogue", "vinyl", "download", "digital", "latin", "metal", "alternative", "blues", "world", "reggae",
        "kid", "heatseek", "year", "streaming", "physical", "tastemaker", "budget", "compilation", "midprice", "mid price", "gospel", "comedy",
        "urban", "international", "domestic", "singles", "songs", "cash box", "cashbox", "record world", "pop albums (", "contemporary",
    ];
    if SMALL.iter().any(|word| name.contains(word)) {
        return None;
    }
    const STARTS: &[(&str, &str)] = &[
        ("us ", "US"), ("u.s. ", "US"), ("billboard 200", "US"), ("american", "US"), ("united states", "US"), ("uk ", "GB"), ("u.k. ", "GB"),
        ("british", "GB"), ("united kingdom", "GB"), ("japan", "JP"), ("german", "DE"), ("france", "FR"), ("french", "FR"),
        ("south korea", "KR"), ("canad", "CA"), ("austral", "AU"), ("brazil", "BR"), ("ital", "IT"), ("dutch", "NL"), ("netherlands", "NL"),
        ("spain", "ES"), ("spanish", "ES"), ("swed", "SE"), ("mexic", "MX"), ("belgi", "BE"), ("swiss", "CH"), ("switzerland", "CH"),
        ("norw", "NO"), ("dan", "DK"), ("denmark", "DK"), ("pol", "PL"), ("finnish", "FI"), ("finland", "FI"), ("austria", "AT"),
        ("irish", "IE"), ("ireland", "IE"), ("new zealand", "NZ"), ("portug", "PT"), ("argentin", "AR"), ("gree", "GR"), ("hungar", "HU"),
        ("czech", "CZ"), ("croat", "HR"), ("slovak", "SK"), ("iceland", "IS"), ("taiwan", "TW"),
    ];
    STARTS.iter().find(|(start, _)| name.starts_with(start)).map(|(_, code)| *code)
}

/// The country of a certification's `region`.
pub fn of_name(name: &str) -> Option<&'static str> {
    const NAMES: &[(&str, &str)] = &[
        ("united states", "US"), ("usa", "US"), ("us", "US"), ("united kingdom", "GB"), ("uk", "GB"), ("japan", "JP"), ("germany", "DE"),
        ("france", "FR"), ("south korea", "KR"), ("canada", "CA"), ("australia", "AU"), ("brazil", "BR"), ("italy", "IT"),
        ("netherlands", "NL"), ("the netherlands", "NL"), ("spain", "ES"), ("sweden", "SE"), ("mexico", "MX"), ("belgium", "BE"),
        ("switzerland", "CH"), ("norway", "NO"), ("denmark", "DK"), ("poland", "PL"), ("finland", "FI"), ("austria", "AT"),
        ("ireland", "IE"), ("new zealand", "NZ"), ("portugal", "PT"), ("argentina", "AR"), ("south africa", "ZA"), ("india", "IN"),
        ("greece", "GR"), ("hungary", "HU"), ("czech republic", "CZ"), ("taiwan", "TW"), ("chile", "CL"), ("colombia", "CO"),
        ("iceland", "IS"), ("croatia", "HR"), ("romania", "RO"), ("russia", "RU"), ("turkey", "TR"), ("israel", "IL"), ("singapore", "SG"),
        ("malaysia", "MY"), ("thailand", "TH"), ("indonesia", "ID"), ("philippines", "PH"), ("hong kong", "HK"), ("china", "CN"),
        ("uruguay", "UY"),
    ];
    let name = name.trim().to_lowercase();
    NAMES.iter().find(|(known, _)| *known == name).map(|(_, code)| *code)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_countrys_main_chart_and_nothing_smaller() {
        assert_eq!(of_chart_template("BillboardCanada"), Some("CA"));
        assert_eq!(of_chart_template("UKIndie"), None);
        assert_eq!(of_chart_name("US Billboard 200"), Some("US"));
        assert_eq!(of_chart_name("US Top R&B/Hip-Hop Albums (Billboard)"), None);
        assert_eq!(of_chart_name("Australian Albums (ARIA)"), Some("AU"));
        assert_eq!(of_chart_name("UK Independent Albums (OCC)"), None);
        assert_eq!(of_chart_name("Belgian Albums (Ultratop Flanders)"), Some("BE"));
        assert_eq!(of_name("United Kingdom"), Some("GB"));
        assert!(market_rank("US") < market_rank("FI"));
    }
}
