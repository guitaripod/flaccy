//! How the colours of a cover become a wash that a light page can wear (the
//! Apple clients' `CoverWash`). Laid over it as they are, the colours of a dark
//! cover turn the page grey under its black words. Raised until their hue
//! shows, made more vivid and then taken most of the way to white, they tint it
//! instead.

/// How far every colour goes towards white.
pub const LIFT: f64 = 0.84;
/// What the brightest channel of a dark cover's average is raised to, so that
/// its hue can be told at all.
const LIVELINESS: f64 = 0.7;
/// The most a cover is raised by: what is left of a black one is noise.
const MOST_GAIN: f64 = 6.0;
/// How much further from grey a colour is pulled, so that its hue is still
/// there once most of it is white.
const VIVIDNESS: f64 = 2.0;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CoverWash {
    /// What each channel is multiplied by first.
    pub gain: f64,
}

impl CoverWash {
    /// The wash of a cover whose colours average `average`: red, green and
    /// blue, each from 0 to 1.
    pub fn new(average: [f64; 3]) -> Self {
        let brightest = average.into_iter().fold(0.0, f64::max);
        let gain = if brightest * MOST_GAIN <= LIVELINESS {
            MOST_GAIN
        } else {
            (LIVELINESS / brightest).max(1.0)
        };
        CoverWash { gain }
    }

    /// What a colour of the cover is in the wash.
    pub fn color(&self, color: [f64; 3]) -> [f64; 3] {
        let raised = color.map(|channel| (channel * self.gain).clamp(0.0, 1.0));
        let grey = raised.iter().sum::<f64>() / 3.0;
        raised.map(|channel| {
            let vivid = (grey + (channel - grey) * VIVIDNESS).clamp(0.0, 1.0);
            vivid * (1.0 - LIFT) + LIFT
        })
    }

    /// `rgba`, the pixels of a small picture blurred already, as the wash it
    /// leaves on a light page.
    pub fn picture(rgba: &[u8]) -> Vec<u8> {
        let wash = CoverWash::new(average(rgba));
        rgba.chunks_exact(4)
            .flat_map(|pixel| {
                let [red, green, blue] =
                    wash.color(color(pixel)).map(|channel| (channel * 255.0).round() as u8);
                [red, green, blue, 255]
            })
            .collect()
    }
}

fn average(rgba: &[u8]) -> [f64; 3] {
    let mut sum = [0.0; 3];
    for pixel in rgba.chunks_exact(4) {
        for (total, channel) in sum.iter_mut().zip(color(pixel)) {
            *total += channel;
        }
    }
    sum.map(|total| total / (rgba.len() / 4).max(1) as f64)
}

fn color(pixel: &[u8]) -> [f64; 3] {
    [pixel[0], pixel[1], pixel[2]].map(|channel| f64::from(channel) / 255.0)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn assert_near(color: [f64; 3], expected: [f64; 3]) {
        for (channel, wanted) in color.into_iter().zip(expected) {
            assert!((channel - wanted).abs() < 0.001, "{color:?} is not {expected:?}");
        }
    }

    #[test]
    fn a_dark_cover_tints_the_page_in_its_own_hue() {
        let wash = CoverWash::new([0.10, 0.08, 0.14]);
        assert!((wash.gain - 5.0).abs() < 0.001);
        assert_near(wash.color([0.10, 0.08, 0.14]), [0.9147, 0.8827, 0.9787]);
    }

    #[test]
    fn a_bright_cover_is_only_thinned_out() {
        let wash = CoverWash::new([0.9, 0.7, 0.2]);
        assert_eq!(wash.gain, 1.0);
        assert_near(wash.color([1.0; 3]), [1.0; 3]);
        assert_near(wash.color([0.9, 0.7, 0.2]), [1.0, 0.968, 0.84]);
    }

    #[test]
    fn a_grey_cover_stays_grey() {
        assert_near(CoverWash::new([0.3; 3]).color([0.3; 3]), [0.952; 3]);
    }

    #[test]
    fn a_black_cover_stays_calm() {
        let wash = CoverWash::new([0.0; 3]);
        assert_eq!(wash.gain, 6.0);
        assert_near(wash.color([0.0; 3]), [LIFT; 3]);
    }

    #[test]
    fn no_cover_makes_the_page_too_dark_for_its_words() {
        for step in 0..216 {
            let color = [step / 36, step / 6 % 6, step % 6].map(|part| f64::from(part) / 5.0);
            for channel in CoverWash::new(color).color(color) {
                assert!((LIFT - 0.001..=1.001).contains(&channel), "{color:?}");
            }
        }
    }

    #[test]
    fn a_picture_is_washed_pixel_by_pixel() {
        let washed = CoverWash::picture(&[26, 20, 36, 255, 26, 20, 36, 90]);
        assert_eq!(washed.len(), 8);
        assert_eq!(washed[..4], washed[4..]);
        assert!(washed[2] > washed[0] && washed[0] > washed[1]);
        assert_eq!(washed[7], 255);
        assert!(CoverWash::picture(&[]).is_empty());
    }
}
