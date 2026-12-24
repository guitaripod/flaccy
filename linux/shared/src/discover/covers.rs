//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Discover/DiscoverCovers.swift`.
//!
//! Writes out the address of a cover from the part of it the catalogue keeps,
//! and says how a cover's colours may stand behind words.

/// The sizes covers are asked for in, so the same picture is fetched once for
/// every place that shows it and Apple's servers have it ready.
const SIZES: [u32; 5] = [200, 400, 600, 1000, 1500];

/// Where the cover `art` is, square and at least `pixels` wide as far as the
/// sizes go. `None` when the album has no cover.
pub fn address(art: &str, pixels: u32) -> Option<String> {
    let path = match art.split('/').collect::<Vec<_>>().as_slice() {
        [series, id, file] => format!("{series}/v4/{}/{}/{}/{id}/{file}", id.get(..2)?, id.get(2..4)?, id.get(4..6)?),
        [_, _, _, _, ..] => art.to_string(),
        _ => return None,
    };
    let size = SIZES.into_iter().find(|size| *size >= pixels).unwrap_or(SIZES[SIZES.len() - 1]);
    Some(format!("https://is1-ssl.mzstatic.com/image/thumb/{path}/{size}x{size}bb.jpg"))
}

/// What the cover `art` is kept under, which no other is: its own id, or the
/// whole path of one from Apple's first years, which has none.
pub fn name(art: &str) -> String {
    match art.split('/').collect::<Vec<_>>().as_slice() {
        [_, id, _] => (*id).to_string(),
        parts => parts.join("-"),
    }
}

/// The part of a cover's address that is its own, which `address` writes out
/// again: `Music126/dd50c790-…/634904032463.png` for
/// `https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/dd/50/c7/dd50c790-…/634904032463.png/100x100bb.jpg`.
/// The path of an album that came to the stores in their first years is kept
/// whole, for nothing in it is said twice: `Music/03/c5/d4/mzi.ldvrmhxt.jpg`.
pub fn packed(address: &str) -> Option<String> {
    let path = address.split("/image/thumb/").nth(1)?;
    let (path, _size) = path.rsplit_once('/')?;
    let parts: Vec<&str> = path.split('/').collect();
    match parts.as_slice() {
        [series, "v4", a, b, c, id, file] if id.starts_with(&format!("{a}{b}{c}")) => Some(format!("{series}/{id}/{file}")),
        [_, _, _, _, ..] => Some(path.to_string()),
        _ => None,
    }
}

/// How light a cover's wash is, from 0 for black to 1 for white: the grey as
/// bright as where its lightest fifth begins. A small bright spot counts for
/// nothing.
pub fn light(colours: impl IntoIterator<Item = [u8; 3]>) -> f64 {
    let mut greys: Vec<f64> = colours.into_iter().map(grey).collect();
    greys.sort_by(f64::total_cmp);
    greys.get(greys.len() * 4 / 5).copied().unwrap_or(0.0)
}

/// The grey as bright as a colour, out of 1.
fn grey([red, green, blue]: [u8; 3]) -> f64 {
    let linear = |part: u8| (f64::from(part) / 255.0).powf(2.2);
    (0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)).powf(1.0 / 2.2)
}

/// How much black has to lie over a wash that light for white words to stand
/// out from it seven to one, and the fainter lines among them four and a half.
pub fn shade(light: f64) -> f64 {
    1.0 - 0.35 / light.max(0.35)
}

/// How strongly a dark page may wear a wash that light behind its top, for its
/// words and links to stand out from it: a white cover would light it up. A
/// light page wears a `CoverWash` instead.
pub fn strength(light: f64) -> f64 {
    (0.28 / light.max(0.01)).min(0.6)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn v4_a_wash_is_as_light_as_its_lightest_fifth_and_a_bright_spot_counts_for_nothing() {
        let near = |one: f64, other: f64| assert!((one - other).abs() < 0.001, "{one} is not {other}");
        near(light([[255; 3]; 10]), 1.0);
        near(light([[0; 3]; 10]), 0.0);
        near(light([]), 0.0);
        near(light([[128; 3]; 10]), 0.502);
        near(light([[255, 0, 0]; 4]), 0.495);
        near(light([[0, 255, 0]; 4]), 0.859);
        let mostly_dark = |bright: usize| (0..10).map(move |place| if place < bright { [255; 3] } else { [51; 3] });
        near(light(mostly_dark(1)), 0.2);
        near(light(mostly_dark(2)), 1.0);
    }

    #[test]
    fn v5_the_lighter_the_cover_the_deeper_the_shade_and_the_fainter_the_page_wears_it() {
        let near = |one: f64, other: f64| assert!((one - other).abs() < 0.001, "{one} is not {other}");
        near(shade(0.2), 0.0);
        near(shade(0.6), 0.417);
        near(shade(1.0), 0.65);
        near(strength(0.0), 0.6);
        near(strength(0.3), 0.6);
        near(strength(1.0), 0.28);
    }

    #[test]
    fn v1_an_address_is_written_out_in_a_size_that_covers_it() {
        let art = "Music126/dd50c790-99ac-d3d0-5ab8-e3891fb8fd52/634904032463.png";
        let at = |size: u32| {
            Some(format!(
                "https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/dd/50/c7/dd50c790-99ac-d3d0-5ab8-e3891fb8fd52/634904032463.png/{size}x{size}bb.jpg"
            ))
        };
        assert_eq!(address(art, 1), at(200));
        assert_eq!(address(art, 201), at(400));
        assert_eq!(address(art, 600), at(600));
        assert_eq!(address(art, 4000), at(1500));
        assert_eq!(address("", 200), None);
        assert_eq!(address("Music126/dd", 200), None);
    }

    #[test]
    fn v2_an_address_is_packed_to_what_is_its_own() {
        let art = "Music126/dd50c790-99ac-d3d0-5ab8-e3891fb8fd52/634904032463.png";
        assert_eq!(address(art, 100).as_deref().and_then(packed).as_deref(), Some(art));
        assert_eq!(packed("https://example.com/a.jpg"), None);
        assert_eq!(packed("https://is1-ssl.mzstatic.com/image/thumb/a/b.jpg/100x100bb.jpg"), None);
    }

    #[test]
    fn v3_the_addresses_of_the_first_years_are_kept_whole() {
        for art in ["Music/03/c5/d4/mzi.ldvrmhxt.jpg", "Music/y2005/m09/d19/h20/mzi.ykiinwgl.jpg", "Features/3d/33/c8/dj.tbmerqlj.jpg"] {
            let url = address(art, 600).expect("it has a cover");
            assert_eq!(url, format!("https://is1-ssl.mzstatic.com/image/thumb/{art}/600x600bb.jpg"));
            assert_eq!(packed(&url).as_deref(), Some(art));
        }
    }
}
