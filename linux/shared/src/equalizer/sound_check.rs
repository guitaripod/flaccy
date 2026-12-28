//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Equalizer/SoundCheck.swift`.
//!
//! Sound Check: every song played at the same loudness. Each song's measured
//! integrated loudness gives it a level, in tenths of a decibel like a song's
//! own volume, that brings it to the target; a quiet song is raised only as
//! far as its loudest sample allows, so normalizing never clips. The level adds
//! to the song's own volume and rides the same equalizer stage.

use super::song_gain;

/// The loudness every song is brought to, the level Apple Music and most
/// streaming services normalize to.
pub const TARGET_LUFS: f64 = -16.0;

/// A level for a measured song: 0 for silence, otherwise the distance to the
/// target, raised no further than the song's peak leaves room for and kept
/// inside what a song's own volume may span.
pub fn tenths(lufs: Option<f64>, peak: f64) -> i32 {
    let Some(lufs) = lufs.filter(|value| value.is_finite()) else {
        return 0;
    };
    let mut decibels = TARGET_LUFS - lufs;
    if decibels > 0.0 {
        let headroom = if peak > 0.0 { -20.0 * peak.log10() } else { 0.0 };
        decibels = decibels.min(headroom.max(0.0));
    }
    song_gain::clamped((decibels * 10.0).round().clamp(-10_000.0, 10_000.0) as i32)
}

/// The level a song plays at: its own volume, its album's and its Sound
/// Check level together.
pub fn combined(song_gain: i32, album_gain: i32, sound_check: i32) -> i32 {
    song_gain::clamped(song_gain.saturating_add(album_gain).saturating_add(sound_check))
}

/// A measured loudness as people read it, "−9.8 LUFS", with a true minus sign.
pub fn label(lufs: f64) -> String {
    let sign = if lufs < -0.05 { "\u{2212}" } else { "" };
    format!("{sign}{:.1} LUFS", lufs.abs())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn loud_songs_come_down_to_the_target() {
        assert_eq!(tenths(Some(-8.0), 1.0), -80);
        assert_eq!(tenths(Some(-16.0), 1.0), 0);
        assert_eq!(tenths(Some(0.0), 1.0), -120);
    }

    #[test]
    fn quiet_songs_rise_only_as_far_as_their_peak_allows() {
        assert_eq!(tenths(Some(-22.0), 10f64.powf(-10.0 / 20.0)), 60);
        assert_eq!(tenths(Some(-22.0), 10f64.powf(-3.0 / 20.0)), 30);
        assert_eq!(tenths(Some(-22.0), 1.0), 0);
        assert_eq!(tenths(Some(-40.0), 0.01), 120);
        assert_eq!(tenths(Some(f64::NAN), 0.5), 0);
        assert_eq!(tenths(None, 0.5), 0);
    }

    #[test]
    fn the_songs_own_volume_adds_on_top() {
        assert_eq!(combined(30, 0, -50), -20);
        assert_eq!(combined(100, 0, 60), 120);
        assert_eq!(combined(20, -50, 10), -20);
        assert_eq!(combined(-30, 30, 0), 0);
        assert_eq!(combined(-100, -60, 0), -120);
    }

    #[test]
    fn loudness_reads_with_a_true_minus() {
        assert_eq!(label(-9.84), "\u{2212}9.8 LUFS");
        assert_eq!(label(-0.01), "0.0 LUFS");
    }
}
