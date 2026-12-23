//! Mirrors `Features/Artwork/ArtworkPalette.swift`: the colour a cover is mostly
//! in, which stands in for it while it loads and tints what is drawn around it.

/// k-means-lite dominant color mirroring ArtworkPalette: 24x24 downsample,
/// k=4, exactly 6 iterations, returns the centroid of the largest cluster.
pub fn dominant_color(rgba: &[u8], width: u32, height: u32) -> (u8, u8, u8) {
    let mut pixels: Vec<[f64; 3]> = Vec::new();
    if width == 0 || height == 0 {
        return (72, 72, 96);
    }
    for y in 0..24u32 {
        for x in 0..24u32 {
            let sx = x * width / 24;
            let sy = y * height / 24;
            let idx = ((sy * width + sx) * 4) as usize;
            if idx + 2 < rgba.len() {
                pixels.push([rgba[idx] as f64, rgba[idx + 1] as f64, rgba[idx + 2] as f64]);
            }
        }
    }
    if pixels.is_empty() {
        return (72, 72, 96);
    }
    let k = 4usize.min(pixels.len());
    let mut centroids: Vec<[f64; 3]> = (0..k).map(|i| pixels[i * pixels.len() / k]).collect();
    let mut assignments = vec![0usize; pixels.len()];
    for _ in 0..6 {
        for (pi, pixel) in pixels.iter().enumerate() {
            let mut best = 0;
            let mut best_dist = f64::MAX;
            for (ci, centroid) in centroids.iter().enumerate() {
                let dist = (0..3).map(|c| (pixel[c] - centroid[c]).powi(2)).sum();
                if dist < best_dist {
                    best_dist = dist;
                    best = ci;
                }
            }
            assignments[pi] = best;
        }
        for (ci, centroid) in centroids.iter_mut().enumerate() {
            let members: Vec<&[f64; 3]> = pixels
                .iter()
                .zip(&assignments)
                .filter(|(_, a)| **a == ci)
                .map(|(p, _)| p)
                .collect();
            if members.is_empty() {
                continue;
            }
            for c in 0..3 {
                centroid[c] = members.iter().map(|m| m[c]).sum::<f64>() / members.len() as f64;
            }
        }
    }
    let mut counts = vec![0usize; k];
    for a in &assignments {
        counts[*a] += 1;
    }
    let winner = counts
        .iter()
        .enumerate()
        .max_by_key(|(_, c)| **c)
        .map(|(i, _)| i)
        .unwrap_or(0);
    (
        centroids[winner][0].round() as u8,
        centroids[winner][1].round() as u8,
        centroids[winner][2].round() as u8,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn painted(width: u32, height: u32, colour: impl Fn(u32, u32) -> [u8; 3]) -> Vec<u8> {
        (0..height).flat_map(|y| (0..width).map(move |x| (x, y))).flat_map(|(x, y)| { let [r, g, b] = colour(x, y); [r, g, b, 255] }).collect()
    }

    #[test]
    fn the_larger_part_wins() {
        let cover = painted(48, 48, |x, _| if x < 34 { [200, 40, 30] } else { [10, 20, 240] });
        assert_eq!(dominant_color(&cover, 48, 48), (200, 40, 30));
        assert_eq!(dominant_color(&[], 0, 0), (72, 72, 96));
    }
}
