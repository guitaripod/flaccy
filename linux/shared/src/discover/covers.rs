//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Discover/DiscoverCovers.swift`.
//!
//! Writes out the address of a cover from the part of it the catalogue keeps.

/// The sizes covers are asked for in, so the same picture is fetched once for
/// every place that shows it and Apple's servers have it ready.
const SIZES: [u32; 5] = [200, 400, 600, 1000, 1500];

/// Where the cover `art` is, square and at least `pixels` wide as far as the
/// sizes go. `None` when the album has no cover.
pub fn address(art: &str, pixels: u32) -> Option<String> {
    let mut parts = art.splitn(3, '/');
    let (series, id, file) = (parts.next()?, parts.next()?, parts.next()?);
    let (a, b, c) = (id.get(..2)?, id.get(2..4)?, id.get(4..6)?);
    let size = SIZES.into_iter().find(|size| *size >= pixels).unwrap_or(SIZES[SIZES.len() - 1]);
    Some(format!("https://is1-ssl.mzstatic.com/image/thumb/{series}/v4/{a}/{b}/{c}/{id}/{file}/{size}x{size}bb.jpg"))
}

#[cfg(test)]
mod tests {
    use super::*;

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
}
