//! What a song sounds like, measured from its audio: how many beats a minute it
//! has, its key, and how much energy it plays with. Signal processing, not a
//! model: the same samples always give the same answer, on any computer and
//! without the network. [`SoundAnalyzer`] is fed while a song is decoded for
//! Sound Check, so both come out of one pass.

mod musical_key;

pub use musical_key::MusicalKey;

use std::collections::VecDeque;

/// Raised whenever a change here gives songs other answers, so that every song is measured again.
pub const VERSION: i64 = 1;

/// How much of a song is listened to at most, in seconds: a mix of hours has no one tempo or key.
const LONGEST: f64 = 1200.0;

/// The shortest sound that has a tempo or a key, in seconds.
const SHORTEST: f64 = 10.0;

/// How often a second the strikes are looked at.
const LOOKS: f64 = 200.0;

/// The slowest and the fastest a beat is taken to be.
const TEMPOS: (f64, f64) = (70.0, 180.0);

/// How much more is struck on the beat than on average, and how alike the
/// strikes are a few beats later, at the least, for a song to have a tempo.
/// Below that a wrong answer is as likely as a right one.
const CLEAR_BEAT: f64 = 1.25;
const CLEAR_REPEAT: f64 = 0.05;

/// The rate the notes are listened to at.
const NOTE_RATE: f64 = 11_025.0;

/// What a song sounds like.
#[derive(Clone, Debug, PartialEq)]
pub struct SoundAnalysis {
    /// Beats a minute; `None` for a song nobody could tap along to.
    pub tempo: Option<f64>,
    pub key: Option<MusicalKey>,
    /// How much is struck, on average, and how much of the sound is high, in decibels.
    pub drive: f64,
    pub brightness: f64,
}

impl SoundAnalysis {
    /// How much energy a song has, from 1 for a lullaby to 10 for the wildest, given how loud it is in LUFS. The same
    /// song has the same energy in every library.
    pub fn energy(&self, lufs: f64) -> i64 {
        let share = |value: f64, from: f64, to: f64| ((value - from) / (to - from)).clamp(0.0, 1.0);
        let felt = 0.55 * share(lufs, -22.0, -5.5) + 0.25 * share(self.brightness, -19.0, -7.5) + 0.2 * share(self.drive, 90.0, 230.0);
        1 + (9.0 * felt).round() as i64
    }
}

/// Listens to a song a buffer at a time.
pub struct SoundAnalyzer {
    channels: usize,
    looks: f64,
    note_rate: f64,
    samples_left: u64,
    ear: Ear,
    notes: Decimator,
}

impl SoundAnalyzer {
    pub fn new(sample_rate: f64, channels: usize) -> Self {
        let hop = (sample_rate / LOOKS).round().max(1.0) as usize;
        let every = (sample_rate / NOTE_RATE).round().max(1.0) as usize;
        Self {
            channels: channels.max(1),
            looks: sample_rate / hop as f64,
            note_rate: sample_rate / every as f64,
            samples_left: (LONGEST * sample_rate) as u64,
            ear: Ear::new(sample_rate, hop),
            notes: Decimator { every, sum: 0.0, count: 0, kept: Vec::new() },
        }
    }

    /// Takes interleaved samples, whole frames at a time.
    pub fn feed(&mut self, samples: &[f32]) {
        for frame in samples.chunks_exact(self.channels) {
            if self.samples_left == 0 {
                return;
            }
            self.samples_left -= 1;
            let value = f64::from(frame.iter().sum::<f32>()) / self.channels as f64;
            self.ear.take(value);
            self.notes.take(value);
        }
    }

    /// What was heard; `None` for silence and for a sound too short to be a song.
    pub fn result(self) -> Option<SoundAnalysis> {
        let pulse = self.ear.pulse(self.looks);
        if (pulse.strikes.len() as f64) < SHORTEST * self.looks || !pulse.is_heard() {
            return None;
        }
        Some(SoundAnalysis {
            tempo: pulse.tempo(),
            key: musical_key::of(&self.notes.kept, self.note_rate),
            drive: pulse.drive(),
            brightness: pulse.brightness,
        })
    }
}

/// Averages so many samples into one.
struct Decimator {
    every: usize,
    sum: f64,
    count: usize,
    kept: Vec<f32>,
}

impl Decimator {
    fn take(&mut self, value: f64) {
        self.sum += value;
        self.count += 1;
        if self.count == self.every {
            self.kept.push((self.sum / self.every as f64) as f32);
            self.sum = 0.0;
            self.count = 0;
        }
    }
}

/// The power of the lows, the middle and the highs, a look at a time.
struct Ear {
    hop: usize,
    keeps: [f64; 2],
    slow: [f64; 2],
    power: [f64; 3],
    count: usize,
    bands: [Vec<f32>; 3],
}

impl Ear {
    const EDGES: [f64; 2] = [180.0, 2500.0];

    fn new(sample_rate: f64, hop: usize) -> Self {
        Self {
            hop,
            keeps: Self::EDGES.map(|edge| (-std::f64::consts::TAU * edge / sample_rate).exp()),
            slow: [0.0; 2],
            power: [0.0; 3],
            count: 0,
            bands: Default::default(),
        }
    }

    fn take(&mut self, value: f64) {
        for (slow, keep) in self.slow.iter_mut().zip(self.keeps) {
            *slow = value + (*slow - value) * keep;
        }
        let parts = [self.slow[0], self.slow[1] - self.slow[0], value - self.slow[1]];
        self.power.iter_mut().zip(parts).for_each(|(sum, part)| *sum += part * part);
        self.count += 1;
        if self.count == self.hop {
            for (band, sum) in self.bands.iter_mut().zip(self.power) {
                band.push((sum / self.hop as f64) as f32);
            }
            self.power = [0.0; 3];
            self.count = 0;
        }
    }

    fn pulse(&self, looks: f64) -> Pulse {
        const BACK: usize = 3;
        let mean = |band: &Vec<f32>| band.iter().map(|power| f64::from(*power)).sum::<f64>() / band.len().max(1) as f64;
        let means = [0, 1, 2].map(|band| mean(&self.bands[band]));
        let all = means.iter().sum::<f64>();
        let felt: Vec<Vec<f64>> = self
            .bands
            .iter()
            .map(|band| band.iter().map(|power| (1.0 + 3e4 * f64::from(*power)).ln()).collect())
            .collect();
        let rise = |band: &Vec<f64>, at: usize| (band[at] - band[at.saturating_sub(BACK)]).max(0.0);
        let struck = |bands: &[Vec<f64>]| -> Vec<f64> {
            (0..self.bands[0].len()).map(|at| bands.iter().map(|band| rise(band, at)).sum()).collect()
        };
        Pulse {
            strikes: struck(&felt),
            snares: struck(&felt[1..]),
            looks,
            power: all,
            brightness: 10.0 * (means[2].max(1e-12) / all.max(1e-12)).log10(),
        }
    }
}

/// What is struck in a song, `looks` times a second.
struct Pulse {
    strikes: Vec<f64>,
    /// The same without the lows, where the snare is and the bass drum is not.
    snares: Vec<f64>,
    looks: f64,
    power: f64,
    brightness: f64,
}

impl Pulse {
    fn is_heard(&self) -> bool {
        self.power > 1e-9
    }

    /// How much is struck a second.
    fn drive(&self) -> f64 {
        self.strikes.iter().sum::<f64>() / self.strikes.len().max(1) as f64 * self.looks
    }

    /// How fast people take the song to be.
    fn tempo(&self) -> Option<f64> {
        let tempo = self.likeliest_tempo()?;
        let felt = if self.is_twice_as_fast(tempo) { 2.0 * tempo } else { tempo };
        Some((felt * 10.0).round() / 10.0)
    }

    /// Whether a song that seems slow is a fast one, as punk, metal and drum and bass are. In a slow song the snare
    /// falls on every other beat, so what is heard above the bass drum comes again after two beats more than after
    /// one. Where it comes again after one just as much, the snare falls between the beats, and the beat is twice as
    /// fast. Rap does that too, over many more strikes and with less of a hiss, and ballads over fewer.
    fn is_twice_as_fast(&self, tempo: f64) -> bool {
        const SEEMS: std::ops::Range<f64> = 84.0..100.0;
        const SNARE_EVERY_BEAT: f64 = 0.93;
        const FAST_DRIVE: std::ops::Range<f64> = 146.0..177.0;
        const GUITARS: f64 = -12.0;
        let beat = 60.0 / tempo * self.looks;
        SEEMS.contains(&tempo)
            && self.brightness > GUITARS
            && FAST_DRIVE.contains(&self.drive())
            && snares_again(&self.snares, beat) >= SNARE_EVERY_BEAT * snares_again(&self.snares, 2.0 * beat)
    }

    /// The beats a minute at which most of what is struck comes again. A tempo
    /// people tap along to is likelier than one half or twice as fast.
    fn likeliest_tempo(&self) -> Option<f64> {
        const LIKELY: f64 = 118.0;
        const WIDTH: f64 = 0.75;
        const STEP: f64 = 0.0015;
        const CANDIDATES: usize = 6;
        let again = self.repeats();
        let at = |lag: f64| {
            let (low, part) = (lag.floor() as usize, lag.fract());
            again.get(low).zip(again.get(low + 1)).map_or(0.0, |(a, b)| a + (b - a) * part)
        };
        let comes_again = |tempo: f64| {
            let beat = 60.0 / tempo * self.looks;
            [1.0, 2.0, 4.0].map(|beats| at(beats * beat)).into_iter().fold(0.0, f64::max) / again[0].max(1e-12)
        };
        let speaks = |tempo: f64| {
            let beat = 60.0 / tempo * self.looks;
            let comes = at(beat) + 0.8 * at(2.0 * beat) + 0.7 * at(4.0 * beat) + 0.35 * at(beat / 2.0);
            comes * (-0.5 * ((tempo / LIKELY).log2() / WIDTH).powi(2)).exp()
        };
        let count = ((TEMPOS.1 / TEMPOS.0).ln() / STEP) as usize;
        let told: Vec<(f64, f64)> = (0..=count)
            .map(|step| TEMPOS.0 * (step as f64 * STEP).exp())
            .map(|tempo| (tempo, speaks(tempo)))
            .collect();
        let mut peaks: Vec<(f64, f64)> = told
            .windows(3)
            .filter(|near| near[1].1 >= near[0].1 && near[1].1 > near[2].1)
            .map(|near| near[1])
            .collect();
        peaks.sort_by(|a, b| b.1.total_cmp(&a.1));
        let most = peaks.first()?.1.max(1e-12);
        peaks
            .into_iter()
            .take(CANDIDATES)
            .map(|(tempo, speaks)| (tempo, (speaks / most).max(0.0).sqrt(), self.on_beat(tempo)))
            .max_by(|a, b| (a.1 * a.2).total_cmp(&(b.1 * b.2)))
            .filter(|(tempo, _, on_beat)| *on_beat >= CLEAR_BEAT && comes_again(*tempo) >= CLEAR_REPEAT)
            .map(|(tempo, _, _)| tempo)
    }

    /// How alike the strikes are to themselves so many looks later.
    fn repeats(&self) -> Vec<f64> {
        let mean = self.strikes.iter().sum::<f64>() / self.strikes.len().max(1) as f64;
        let even: Vec<f64> = self.strikes.iter().map(|strike| strike - mean).collect();
        let longest = (60.0 / TEMPOS.0 * self.looks * 4.0) as usize + 2;
        (0..=longest)
            .map(|lag| {
                let pairs = even.iter().zip(even.iter().skip(lag));
                pairs.map(|(one, other)| one * other).sum::<f64>() / even.len().saturating_sub(lag).max(1) as f64
            })
            .collect()
    }

    /// How much stronger what is struck on the beat is than what is struck on
    /// average, at a tempo. The beat may begin anywhere in each stretch, since
    /// people do not keep time for a whole song.
    fn on_beat(&self, tempo: f64) -> f64 {
        const STRETCH: f64 = 12.0;
        let reach = loudest_near(&self.strikes, 2);
        let look = (STRETCH * self.looks) as usize;
        let beat = 60.0 / tempo * self.looks;
        let count = ((look as f64 / beat) as usize).saturating_sub(1).max(1);
        let mut all: Vec<f64> = (0..reach.len().saturating_sub(look))
            .step_by(look)
            .map(|from| {
                let usual = reach[from..from + look].iter().sum::<f64>() / look as f64;
                let on = |start: usize| {
                    (0..count).map(|number| reach[from + start + (number as f64 * beat) as usize]).sum::<f64>() / count as f64
                };
                (0..beat as usize).step_by(2).map(on).fold(0.0, f64::max) / usual.max(1e-6)
            })
            .collect();
        all.sort_by(f64::total_cmp);
        all.get(all.len() / 2).copied().unwrap_or(0.0)
    }
}

/// How alike the snares are to themselves `lag` looks later, give or take one.
fn snares_again(snares: &[f64], lag: f64) -> f64 {
    let mean = snares.iter().sum::<f64>() / snares.len().max(1) as f64;
    let alike = |lag: usize| {
        let pairs = snares.iter().zip(snares.iter().skip(lag));
        pairs.map(|(one, other)| (one - mean) * (other - mean)).sum::<f64>() / snares.len().saturating_sub(lag).max(1) as f64
    };
    let lag = lag.round() as usize;
    (lag.saturating_sub(1)..=lag + 1).map(alike).fold(f64::MIN, f64::max)
}

/// Each value's largest neighbour within `reach`, itself included.
fn loudest_near(values: &[f64], reach: usize) -> Vec<f64> {
    let mut line: VecDeque<usize> = VecDeque::new();
    let mut out = Vec::with_capacity(values.len());
    for end in 0..values.len() + reach {
        if let Some(value) = values.get(end) {
            while line.back().is_some_and(|last| values[*last] <= *value) {
                line.pop_back();
            }
            line.push_back(end);
        }
        if end >= reach {
            let at = end - reach;
            while line.front().is_some_and(|first| *first + reach < at) {
                line.pop_front();
            }
            out.push(line.front().map_or(0.0, |first| values[*first]));
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    const RATE: usize = 44_100;

    /// `seconds` of a mono sound, one sample at a time.
    fn sound(seconds: usize, sample: impl Fn(f64) -> f64) -> Vec<f32> {
        (0..seconds * RATE).map(|at| sample(at as f64 / RATE as f64) as f32).collect()
    }

    fn heard(sound: &[f32], channels: usize) -> Option<SoundAnalysis> {
        let mut analyzer = SoundAnalyzer::new(RATE as f64, channels);
        sound.chunks(4096 * channels).for_each(|part| analyzer.feed(part));
        analyzer.result()
    }

    fn click(since: f64) -> f64 {
        (std::f64::consts::TAU * 60.0 * since).sin() * (-since * 25.0).exp() + 0.3 * (since * 40_000.0).sin() * (-since * 90.0).exp()
    }

    fn chord(at: f64, pitches: &[f64]) -> f64 {
        pitches.iter().map(|pitch| (std::f64::consts::TAU * pitch * at).sin()).sum::<f64>() * 0.08
    }

    #[test]
    fn a_steady_beat_has_its_tempo() {
        for tempo in [76.0, 104.0, 128.0, 140.0] {
            let beats = sound(40, |at| 0.6 * click(at % (60.0 / tempo)));
            let found = heard(&beats, 1).unwrap().tempo.unwrap();
            assert!((found - tempo).abs() < 0.8, "{tempo} was heard as {found}");
        }
    }

    #[test]
    fn a_held_chord_has_a_key_and_no_tempo() {
        let a_minor = sound(30, |at| chord(at, &[220.0, 261.63, 329.63, 440.0]));
        let found = heard(&a_minor, 1).unwrap();
        assert_eq!(found.key.unwrap().text(), "Am");
        assert_eq!(found.tempo, None);
    }

    #[test]
    fn channels_are_heard_together() {
        let mono = sound(20, |at| 0.6 * click(at % 0.5) + chord(at, &[261.63, 329.63, 392.0]));
        let stereo: Vec<f32> = mono.iter().flat_map(|value| [*value, *value]).collect();
        let (one, two) = (heard(&mono, 1).unwrap(), heard(&stereo, 2).unwrap());
        assert_eq!(one.tempo, two.tempo);
        assert_eq!(one.key, two.key);
        assert_eq!(one.key.unwrap().text(), "C");
    }

    #[test]
    fn silence_and_a_short_sound_say_nothing() {
        assert_eq!(heard(&sound(30, |_| 0.0), 1), None);
        assert_eq!(heard(&sound(5, |at| click(at % 0.5)), 1), None);
        assert_eq!(heard(&[], 2), None);
    }

    #[test]
    fn energy_rises_with_loudness_and_stays_in_its_range() {
        let quiet = SoundAnalysis { tempo: None, key: None, drive: 20.0, brightness: -40.0 };
        let wild = SoundAnalysis { drive: 400.0, brightness: -2.0, ..quiet.clone() };
        assert_eq!(quiet.energy(-60.0), 1);
        assert_eq!(wild.energy(0.0), 10);
        assert!(quiet.energy(-8.0) > quiet.energy(-20.0));
    }

    #[test]
    fn the_loudest_neighbour_is_found_on_either_side() {
        assert_eq!(loudest_near(&[1.0, 5.0, 2.0, 0.0, 0.0, 3.0], 1), [5.0, 5.0, 5.0, 2.0, 3.0, 3.0]);
        assert_eq!(loudest_near(&[], 2), Vec::<f64>::new());
    }
}
