//! In which key a song is. The pitches that stand out are gathered into the
//! twelve notes, and the notes are compared with what is usual in each of the 24
//! keys. No one way of comparing them is right for every kind of music, so five
//! are asked, and each quarter of the song by itself; where they do not agree, a
//! song has no key rather than a doubtful one.

/// A major or minor key.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MusicalKey {
    /// Semitones above C, 0 to 11.
    pub root: u8,
    pub is_minor: bool,
}

impl MusicalKey {
    const MAJOR: [&'static str; 12] = ["C", "Db", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"];
    const MINOR: [&'static str; 12] = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "G#", "A", "Bb", "B"];

    /// As ID3's `TKEY` and the `INITIALKEY` comment write it: `F#m`, `Bb`.
    pub fn text(self) -> String {
        let root = usize::from(self.root) % 12;
        if self.is_minor {
            format!("{}m", Self::MINOR[root])
        } else {
            Self::MAJOR[root].to_owned()
        }
    }

    /// Reads a key as taggers write it: `F#m`, `F# minor`, `Gbmin`, `8A` on the Camelot wheel.
    pub fn parse(text: &str) -> Option<Self> {
        let text = text.trim();
        Self::on_wheel(text).or_else(|| Self::named(text))
    }

    fn named(text: &str) -> Option<Self> {
        let mut letters = text.chars();
        let natural: i32 = match letters.next()?.to_ascii_uppercase() {
            'C' => 0,
            'D' => 2,
            'E' => 4,
            'F' => 5,
            'G' => 7,
            'A' => 9,
            'B' => 11,
            _ => return None,
        };
        let rest = letters.as_str();
        let (shift, mode) = match rest.chars().next() {
            Some('#' | '♯') => (1, rest.chars().skip(1).collect::<String>()),
            Some('b' | '♭') => (-1, rest.chars().skip(1).collect()),
            _ => (0, rest.to_owned()),
        };
        let is_minor = match mode.trim() {
            "m" => true,
            "M" | "" => false,
            other => match other.to_ascii_lowercase().as_str() {
                "min" | "minor" => true,
                "maj" | "major" => false,
                _ => return None,
            },
        };
        Some(Self { root: (natural + shift).rem_euclid(12) as u8, is_minor })
    }

    fn on_wheel(text: &str) -> Option<Self> {
        let side = text.chars().last()?.to_ascii_uppercase();
        let hour: i32 = text.get(..text.len() - side.len_utf8())?.parse().ok()?;
        if !(1..=12).contains(&hour) {
            return None;
        }
        match side {
            'A' => Some(Self { root: (8 + 7 * (hour - 1)).rem_euclid(12) as u8, is_minor: true }),
            'B' => Some(Self { root: (11 + 7 * (hour - 1)).rem_euclid(12) as u8, is_minor: false }),
            _ => None,
        }
    }
}

/// The fewest of the five comparisons, and of the four quarters, that have to name the same key.
const AGREEING: usize = 4;
const AGREEING_QUARTERS: usize = 3;

/// How long a stretch of samples is taken apart at once.
const FRAME: usize = 8192;

/// A pitch below this is felt more than heard.
const LOWEST: f64 = 60.0;

/// What is quieter than this share of the loudest pitch beside it is noise.
const FAINT: f32 = 0.01;

/// How much of a pitch counts as each overtone of a lower one, against the one before.
const OVERTONE: f64 = 0.6;

/// How often each note above the first is heard in a major and in a minor key.
type Profile = [[f64; 12]; 2];

/// What listeners expect (Krumhansl and Kessler).
const EXPECTED: Profile = [
    [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88],
    [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17],
];

/// Counted in pop and rock, and in electronic music (Faraldo and others).
const POP: Profile = [
    [1.0, 0.0, 0.42, 0.0, 0.53, 0.37, 0.0, 0.77, 0.0, 0.38, 0.21, 0.30],
    [1.0, 0.0, 0.36, 0.39, 0.0, 0.38, 0.0, 0.74, 0.27, 0.0, 0.42, 0.23],
];
const ELECTRONIC: Profile = [
    [5.19, 1.09, 2.63, 1.10, 3.05, 2.72, 1.10, 4.04, 1.10, 2.63, 1.94, 1.86],
    [5.80, 1.17, 2.39, 3.11, 1.17, 2.77, 1.10, 4.53, 2.05, 1.10, 2.85, 1.17],
];

/// How much of each note is heard, from C on.
type Notes = [f64; 12];

/// How well each key fits: the twelve major ones, then the minor ones.
type Fits = [f64; 24];

/// A pitch that stands out, in semitones above MIDI note 0.
struct Peak {
    frame: usize,
    pitch: f64,
    hertz: f64,
    strength: f64,
}

/// Which pitches are gathered: up to how high, and as how many overtones.
#[derive(Clone, Copy)]
struct Reach {
    highest: f64,
    overtones: usize,
}

const WIDE: Reach = Reach { highest: 1200.0, overtones: 4 };
const NARROW: Reach = Reach { highest: 800.0, overtones: 2 };

/// The key of a song, given its samples at `rate`; `None` where it is in doubt.
pub(super) fn of(sound: &[f32], rate: f64) -> Option<MusicalKey> {
    let frames = sound.len() / FRAME;
    let mut peaks = peaks(sound, rate);
    tune(&mut peaks);
    let wide = notes(&peaks, 0..frames, WIDE)?;
    let narrow = notes(&peaks, 0..frames, NARROW)?;
    let asked =
        [fits(&wide, &EXPECTED), fits(&wide, &POP), fits(&wide, &ELECTRONIC), fits(&narrow, &EXPECTED), fits(&narrow, &ELECTRONIC)];
    let best = best_of(&asked);
    let quarter = frames / 4;
    let agrees = |number: usize| {
        notes(&peaks, number * quarter..(number + 1) * quarter, WIDE)
            .is_some_and(|notes| best_of(&[fits(&notes, &EXPECTED), fits(&notes, &ELECTRONIC)]) == best)
    };
    let is_sure = asked.iter().filter(|fits| best_of(&[**fits]) == best).count() >= AGREEING
        && (0..4).filter(|number| agrees(*number)).count() >= AGREEING_QUARTERS;
    is_sure.then_some(MusicalKey { root: (best % 12) as u8, is_minor: best >= 12 })
}

/// The key that fits best by all of `asked` together.
fn best_of(asked: &[Fits]) -> usize {
    let fit = |key: usize| asked.iter().map(|fits| fits[key]).sum::<f64>();
    (0..24).max_by(|a, b| fit(*a).total_cmp(&fit(*b))).unwrap_or(0)
}

/// How alike the notes are to those of each key, from -1 to 1.
fn fits(notes: &Notes, profile: &Profile) -> Fits {
    let spread = |values: &[f64; 12]| {
        let mean = values.iter().sum::<f64>() / 12.0;
        (mean, values.iter().map(|value| (value - mean).powi(2)).sum::<f64>().sqrt().max(1e-12))
    };
    let (mean, width) = spread(notes);
    std::array::from_fn(|key| {
        let usual = &profile[key / 12];
        let (usual_mean, usual_width) = spread(usual);
        let alike = |note: usize| (notes[(note + key % 12) % 12] - mean) * (usual[note] - usual_mean);
        (0..12).map(alike).sum::<f64>() / (width * usual_width)
    })
}

/// How much of each note is heard in some frames, each frame counting the same; `None` when nothing is.
fn notes(peaks: &[Peak], frames: std::ops::Range<usize>, reach: Reach) -> Option<Notes> {
    let mut all = [0.0; 12];
    let heard = peaks.iter().filter(|peak| frames.contains(&peak.frame) && peak.hertz < reach.highest);
    let mut here = [0.0; 12];
    let mut frame = None;
    let mut close = |here: &mut Notes| {
        let most = here.iter().copied().fold(0.0, f64::max);
        if most > 0.0 {
            all.iter_mut().zip(here.iter()).for_each(|(sum, note)| *sum += note / most);
        }
        *here = [0.0; 12];
    };
    for peak in heard {
        if frame.replace(peak.frame) != Some(peak.frame) {
            close(&mut here);
        }
        for overtone in 1..=reach.overtones {
            let pitch = peak.pitch - 12.0 * (overtone as f64).log2();
            let nearest = pitch.round();
            let share = (std::f64::consts::PI * (pitch - nearest)).cos().powi(2) * OVERTONE.powi(overtone as i32 - 1);
            here[(nearest as i64).rem_euclid(12) as usize] += peak.strength * share;
        }
    }
    close(&mut here);
    all.iter().any(|note| *note > 0.0).then_some(all)
}

/// Moves the peaks by what the instruments are tuned away from 440 Hz.
fn tune(peaks: &mut [Peak]) {
    let turn = |peak: &Peak| std::f64::consts::TAU * peak.pitch;
    let (sine, cosine) = peaks.iter().fold((0.0, 0.0), |(sine, cosine), peak| {
        (sine + peak.strength * turn(peak).sin(), cosine + peak.strength * turn(peak).cos())
    });
    let away = f64::atan2(sine, cosine) / std::f64::consts::TAU;
    peaks.iter_mut().for_each(|peak| peak.pitch -= away);
}

/// Every pitch that stands out in a song, in order of time.
fn peaks(sound: &[f32], rate: f64) -> Vec<Peak> {
    let window: Vec<f32> = (0..FRAME)
        .map(|at| (0.5 - 0.5 * (std::f64::consts::TAU * at as f64 / (FRAME - 1) as f64).cos()) as f32)
        .collect();
    let fourier = Fourier::new();
    let width = rate / FRAME as f64;
    let mut found = Vec::new();
    for (frame, part) in sound.as_chunks::<FRAME>().0.iter().enumerate() {
        let windowed: Vec<f32> = part.iter().zip(&window).map(|(value, share)| value * share).collect();
        let strengths = fourier.strengths(&windowed);
        let faint = strengths.iter().copied().fold(0.0, f32::max) * FAINT;
        let highest = ((WIDE.highest / width) as usize + 1).min(strengths.len() - 2);
        for at in 1..=highest {
            let [before, here, after] = [strengths[at - 1], strengths[at], strengths[at + 1]];
            if here <= faint || here <= before || here < after {
                continue;
            }
            let [a, b, c] = [before, here, after].map(|value| f64::from(value.max(1e-9)).ln());
            let aside = 0.5 * (a - c) / (a - 2.0 * b + c).min(-1e-9);
            let hertz = (at as f64 + aside.clamp(-0.5, 0.5)) * width;
            if (LOWEST..WIDE.highest).contains(&hertz) {
                found.push(Peak { frame, pitch: 69.0 + 12.0 * (hertz / 440.0).log2(), hertz, strength: f64::from(here) });
            }
        }
    }
    found
}

/// A discrete Fourier transform of [`FRAME`] samples.
struct Fourier {
    turns: Vec<(f32, f32)>,
}

impl Fourier {
    fn new() -> Self {
        let turn = |at: usize| (-std::f64::consts::TAU * at as f64 / FRAME as f64).sin_cos();
        Self { turns: (0..FRAME / 2).map(turn).map(|(sine, cosine)| (cosine as f32, sine as f32)).collect() }
    }

    /// How strong each frequency is, up to half the rate.
    fn strengths(&self, samples: &[f32]) -> Vec<f32> {
        let bits = FRAME.trailing_zeros();
        let mut values: Vec<(f32, f32)> =
            (0..FRAME).map(|at| (samples[at.reverse_bits() >> (usize::BITS - bits)], 0.0)).collect();
        let mut half = 1;
        while half < FRAME {
            let step = FRAME / (2 * half);
            for block in values.chunks_exact_mut(2 * half) {
                let (low, high) = block.split_at_mut(half);
                for (at, (one, other)) in low.iter_mut().zip(high).enumerate() {
                    let (cosine, sine) = self.turns[at * step];
                    let turned = (other.0 * cosine - other.1 * sine, other.0 * sine + other.1 * cosine);
                    *other = (one.0 - turned.0, one.1 - turned.1);
                    *one = (one.0 + turned.0, one.1 + turned.1);
                }
            }
            half *= 2;
        }
        values[..FRAME / 2].iter().map(|(real, imaginary)| real.hypot(*imaginary)).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const RATE: f64 = 11_025.0;

    /// Four chords of three notes each, over and over, each note with a few overtones.
    fn chords(chords: &[[i32; 3]; 4], cents: f64) -> Vec<f32> {
        let seconds = 60;
        (0..seconds * RATE as usize)
            .map(|at| {
                let time = at as f64 / RATE;
                let chord = chords[(time / 2.0) as usize % 4];
                let tone = |note: i32| {
                    let hertz = 440.0 * 2f64.powf((f64::from(note) - 69.0 + cents / 100.0) / 12.0);
                    (1..=3).map(|part| (std::f64::consts::TAU * hertz * f64::from(part) * time).sin() / f64::from(part * part)).sum::<f64>()
                };
                (chord.map(tone).iter().sum::<f64>() * 0.1) as f32
            })
            .collect()
    }

    #[test]
    fn chords_tell_the_key_in_any_tuning() {
        let g_major = [[55, 59, 62], [60, 64, 67], [62, 66, 69], [55, 59, 62]];
        let e_minor = [[52, 55, 59], [57, 60, 64], [59, 62, 66], [52, 55, 59]];
        for cents in [0.0, 30.0, -40.0] {
            assert_eq!(of(&chords(&g_major, cents), RATE).map(MusicalKey::text).as_deref(), Some("G"), "{cents}");
            assert_eq!(of(&chords(&e_minor, cents), RATE).map(MusicalKey::text).as_deref(), Some("Em"), "{cents}");
        }
    }

    #[test]
    fn a_song_that_wanders_has_no_key() {
        let wandering = [[48, 52, 55], [54, 58, 61], [51, 55, 58], [57, 61, 64]];
        assert_eq!(of(&chords(&wandering, 0.0), RATE), None);
        assert_eq!(of(&[0.0; 40_000], RATE), None);
        assert_eq!(of(&[], RATE), None);
    }

    #[test]
    fn a_tone_stands_out_where_it_is() {
        let tone: Vec<f32> = (0..FRAME).map(|at| (std::f64::consts::TAU * 443.0 * at as f64 / RATE).sin() as f32).collect();
        let found = peaks(&tone, RATE);
        assert_eq!(found.len(), 1);
        assert!((found[0].hertz - 443.0).abs() < 0.2, "{}", found[0].hertz);
    }

    #[test]
    fn keys_are_read_as_taggers_write_them() {
        for (text, expected) in [
            ("F#m", "F#m"),
            ("Gb minor", "F#m"),
            ("Bbmin", "Bbm"),
            ("C", "C"),
            ("Db major", "Db"),
            ("8A", "Am"),
            ("8B", "C"),
            ("1A", "G#m"),
            ("12B", "E"),
        ] {
            assert_eq!(MusicalKey::parse(text).map(MusicalKey::text).as_deref(), Some(expected), "{text}");
        }
        for text in ["", "o", "13A", "H", "A dorian", "♭"] {
            assert_eq!(MusicalKey::parse(text), None, "{text}");
        }
        for root in 0..12 {
            for is_minor in [false, true] {
                let key = MusicalKey { root, is_minor };
                assert_eq!(MusicalKey::parse(&key.text()), Some(key));
            }
        }
    }
}
