//! Which of the pictures inside a song file is its album's cover, the one rule
//! the scan, the artwork editor and the server go by.
//!
//! Mirrors `EmbeddedPicture.cover(ofKinds:)` in FlaccyCore; both halves are
//! pinned by tests asserting the same answers.

use lofty::file::TaggedFileExt;
use lofty::picture::{Picture, PictureType};
use lofty::probe::Probe;
use std::path::Path;

/// The picture among `pictures` that is the cover: the front cover, else one
/// that says nothing in particular, then whatever else there is, the back of
/// the case behind that and an icon last. The first in the file wins a tie.
pub fn cover(pictures: &[Picture]) -> Option<&Picture> {
    pictures.iter().min_by_key(|picture| rank(&picture.pic_type()))
}

/// The bytes of the cover inside the audio file at `path`.
pub fn read(path: &Path) -> Option<Vec<u8>> {
    let tagged = Probe::open(path).ok()?.read().ok()?;
    let tag = tagged.primary_tag().or_else(|| tagged.first_tag())?;
    cover(tag.pictures()).map(|picture| picture.data().to_vec())
}

fn rank(kind: &PictureType) -> u8 {
    match kind {
        PictureType::CoverFront => 0,
        PictureType::Other => 1,
        PictureType::CoverBack => 3,
        PictureType::Icon | PictureType::OtherIcon => 4,
        _ => 2,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn place(kinds: &[u8]) -> Option<usize> {
        let pictures: Vec<Picture> = kinds
            .iter()
            .enumerate()
            .map(|(place, kind)| Picture::new_unchecked(PictureType::from_u8(*kind), None, None, vec![place as u8]))
            .collect();
        cover(&pictures).map(|picture| usize::from(picture.data()[0]))
    }

    #[test]
    fn e1_the_front_cover_wins_and_an_icon_comes_last() {
        assert_eq!(place(&[]), None);
        let answers: [(&[u8], usize); 14] = [
            (&[3], 0),
            (&[0], 0),
            (&[4], 0),
            (&[1], 0),
            (&[0, 3], 1),
            (&[4, 3], 1),
            (&[1, 3, 3], 1),
            (&[4, 0], 1),
            (&[5, 0], 1),
            (&[4, 5], 1),
            (&[1, 4], 1),
            (&[2, 8, 5], 1),
            (&[0, 0], 0),
            (&[5, 6], 0),
        ];
        for (kinds, expected) in answers {
            assert_eq!(place(kinds), Some(expected), "{kinds:?}");
        }
    }
}
