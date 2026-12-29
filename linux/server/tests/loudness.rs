mod common;

use common::TempDir;
use flaccy_server::loudness::{measure, MeasureError};
use flaccy_shared::remote::subsonic_response::ReplayGain;
use std::path::Path;
use std::process::Command;

/// Whether ffmpeg is on PATH; the tests that decode need it and say so when it is missing.
fn have_ffmpeg() -> bool {
    Command::new("ffmpeg").arg("-version").output().is_ok_and(|out| out.status.success())
}

/// Renders `expression` for both channels into a FLAC file of `seconds` at `rate`.
fn render(path: &Path, expression: &str, rate: u32, seconds: f64) {
    let source = format!("aevalsrc={expression}|{expression}:s={rate}:d={seconds}");
    let status = Command::new("ffmpeg")
        .args(["-nostdin", "-v", "error", "-y", "-f", "lavfi", "-i", &source, "-c:a", "flac"])
        .arg(path)
        .status()
        .expect("ffmpeg runs");
    assert!(status.success());
}

#[test]
fn a_stereo_sine_at_minus_20_dbfs_reads_minus_20_lufs() {
    if !have_ffmpeg() {
        eprintln!("skipped: no ffmpeg");
        return;
    }
    let dir = TempDir::new("loudness-sine");
    let file = dir.file("sine.flac");
    render(&file, "0.1*sin(2*PI*997*t)", 48_000, 5.0);
    let result = measure("ffmpeg", &file, 48_000, 2).expect("measured").loudness;
    let lufs = result.lufs.expect("not silent");
    assert!((lufs + 20.0).abs() < 0.3, "{lufs}");
    assert!((result.peak - 0.1).abs() < 0.002, "{}", result.peak);
    let gain = ReplayGain::of_track(result.lufs, result.peak).expect("gain");
    assert!((gain.track_gain.unwrap() - 2.0).abs() < 0.3);
    assert!((gain.track_lufs().unwrap() - lufs).abs() < 0.01);
}

#[test]
fn a_song_is_measured_at_its_own_rate_and_channel_count() {
    if !have_ffmpeg() {
        eprintln!("skipped: no ffmpeg");
        return;
    }
    let dir = TempDir::new("loudness-rates");
    let file = dir.file("hires.flac");
    render(&file, "0.5*sin(2*PI*440*t)", 96_000, 3.0);
    let native = measure("ffmpeg", &file, 96_000, 2).expect("measured").loudness.lufs.unwrap();
    let resampled = measure("ffmpeg", &file, 44_100, 2).expect("measured").loudness.lufs.unwrap();
    assert!((native - resampled).abs() < 0.2, "{native} vs {resampled}");
}

#[test]
fn silence_has_no_loudness() {
    if !have_ffmpeg() {
        eprintln!("skipped: no ffmpeg");
        return;
    }
    let dir = TempDir::new("loudness-silence");
    let file = dir.file("silence.flac");
    render(&file, "0", 44_100, 2.0);
    let result = measure("ffmpeg", &file, 44_100, 2).expect("measured");
    assert_eq!(result.loudness.lufs, None);
    assert_eq!(ReplayGain::of_track(result.loudness.lufs, result.loudness.peak), None);
}

#[test]
fn a_file_that_is_not_audio_fails_with_a_reason() {
    if !have_ffmpeg() {
        eprintln!("skipped: no ffmpeg");
        return;
    }
    let dir = TempDir::new("loudness-broken");
    let file = dir.file("broken.flac");
    std::fs::write(&file, b"not audio at all").unwrap();
    match measure("ffmpeg", &file, 44_100, 2) {
        Err(MeasureError::Failed(reason)) => assert!(!reason.is_empty()),
        other => panic!("{other:?}"),
    }
}

#[test]
fn a_missing_decoder_is_told_apart_from_a_bad_file() {
    let dir = TempDir::new("loudness-missing");
    let file = dir.file("any.flac");
    std::fs::write(&file, b"x").unwrap();
    assert!(matches!(
        measure("/nonexistent/ffmpeg-for-flaccy", &file, 44_100, 2),
        Err(MeasureError::MissingProgram)
    ));
}
