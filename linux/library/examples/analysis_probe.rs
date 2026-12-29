//! Reads file paths from standard input and prints what `sound_analysis` hears in each, one JSON object a line, to
//! compare against published tempos and keys. `FLACCY_PROBE_JOBS` sets how many songs are heard at once.

use flaccy_library::sound_analysis::SoundAnalyzer;
use std::io::{BufRead, Read};
use std::process::{Command, Stdio};
use std::sync::Mutex;

const RATE: u32 = 44_100;

fn main() {
    let jobs = std::env::var("FLACCY_PROBE_JOBS").ok().and_then(|text| text.parse().ok()).unwrap_or(4);
    let paths = Mutex::new(std::io::stdin().lock().lines().map_while(Result::ok).collect::<Vec<_>>());
    std::thread::scope(|scope| {
        for _ in 0..jobs {
            scope.spawn(|| loop {
                let Some(path) = paths.lock().unwrap().pop() else { return };
                println!("{}", heard(&path));
            });
        }
    });
}

fn heard(path: &str) -> serde_json::Value {
    let mut child = Command::new("ffmpeg")
        .args(["-nostdin", "-v", "error", "-i", path, "-map", "0:a:0", "-f", "f32le", "-ac", "2", "-ar", &RATE.to_string(), "-"])
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .expect("ffmpeg runs");
    let mut bytes = Vec::new();
    child.stdout.take().unwrap().read_to_end(&mut bytes).unwrap();
    child.wait().unwrap();
    let samples: Vec<f32> = bytes.chunks_exact(4).map(|four| f32::from_le_bytes(four.try_into().unwrap())).collect();
    let mut analyzer = SoundAnalyzer::new(f64::from(RATE), 2);
    analyzer.feed(&samples);
    let Some(found) = analyzer.result() else { return serde_json::json!({ "path": path }) };
    serde_json::json!({
        "path": path,
        "tempo": found.tempo,
        "key": found.key.map(|key| key.text()),
        "drive": found.drive,
        "brightness": found.brightness,
    })
}
