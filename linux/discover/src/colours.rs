//! Finds the colour each cover is mostly in, which the apps show in its place
//! until it has loaded.

use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Mutex;

use flaccy_shared::discover::covers;
use flaccy_shared::dominant::dominant_color;
use rusqlite::params;

use crate::gather::say;
use crate::http::Http;
use crate::state::{Result, State};

/// How many covers are fetched side by side.
const READERS: usize = 6;
const BATCH: usize = 1_200;
/// The size of the pictures looked at, one Apple's servers have ready.
const PIXELS: u32 = 1;

/// Looks at every cover of `arts` that has no colour yet.
pub fn read(state: &mut State, mut arts: Vec<String>) -> Result<()> {
    let known = crate::gather::colours(state)?;
    arts.retain(|art| !art.is_empty() && !known.contains_key(art));
    arts.sort_unstable();
    arts.dedup();
    say(&format!("{} covers to look at", arts.len()));
    let mut failed = 0;
    for batch in arts.chunks(BATCH) {
        let next = AtomicUsize::new(0);
        let found = Mutex::new(Vec::with_capacity(batch.len()));
        std::thread::scope(|scope| {
            for _ in 0..READERS {
                scope.spawn(|| {
                    let mut http = Http::new();
                    while let Some(art) = batch.get(next.fetch_add(1, Ordering::Relaxed)) {
                        let colour = covers::address(art, PIXELS).and_then(|url| of(&http.get(&url).ok()?));
                        found.lock().expect("nobody fails while holding it").push((art, colour));
                    }
                });
            }
        });
        let found = found.into_inner().expect("everybody is done");
        failed += found.iter().filter(|(_, colour)| colour.is_none()).count();
        let change = state.db.transaction().map_err(|e| e.to_string())?;
        for (art, colour) in found.iter().filter_map(|(art, colour)| Some((art, (*colour)?))) {
            change.execute("INSERT OR REPLACE INTO colour VALUES (?1, ?2)", params![art, format!("{colour:06x}")]).map_err(|e| e.to_string())?;
        }
        change.commit().map_err(|e| e.to_string())?;
    }
    say(&format!("{} looked at, {failed} of them without an answer", arts.len()));
    if failed * 20 > arts.len().max(20) { Err(format!("{failed} covers gave no colour")) } else { Ok(()) }
}

fn of(picture: &[u8]) -> Option<u32> {
    let picture = image::load_from_memory(picture).ok()?.to_rgba8();
    let (r, g, b) = dominant_color(picture.as_raw(), picture.width(), picture.height());
    Some(u32::from(r) << 16 | u32::from(g) << 8 | u32::from(b))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_red_cover_is_red() {
        let mut picture = std::io::Cursor::new(Vec::new());
        image::RgbImage::from_pixel(30, 30, image::Rgb([200, 30, 20])).write_to(&mut picture, image::ImageFormat::Png).unwrap();
        assert_eq!(of(picture.get_ref()), Some(0xc81e14));
        assert_eq!(of(b"nothing"), None);
    }
}
