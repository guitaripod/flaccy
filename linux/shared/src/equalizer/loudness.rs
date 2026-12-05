//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Equalizer/LoudnessMeter.swift`.
//!
//! Integrated loudness and sample peak of one song, measured the way ITU-R
//! BS.1770-4 and EBU R 128 describe: K-weighted mean square over 400 ms blocks
//! stepping every 100 ms, an absolute gate at -70 LUFS and a relative gate
//! 10 LU under the loudness of the blocks that passed it. Fed interleaved
//! samples in any number of chunks, at any sample rate.

/// What a finished measurement found: `lufs` is `None` when the song never
/// rose over the absolute gate (silence), `peak` is the largest sample
/// magnitude, 1.0 at full scale.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct LoudnessResult {
    pub lufs: Option<f64>,
    pub peak: f64,
}

#[derive(Clone, Copy, Debug)]
struct Biquad {
    b0: f64,
    b1: f64,
    b2: f64,
    a1: f64,
    a2: f64,
    z1: f64,
    z2: f64,
}

impl Biquad {
    fn new(b0: f64, b1: f64, b2: f64, a1: f64, a2: f64) -> Self {
        Self { b0, b1, b2, a1, a2, z1: 0.0, z2: 0.0 }
    }

    #[inline(always)]
    fn run(&mut self, x: f64) -> f64 {
        let y = self.b0 * x + self.z1;
        self.z1 = self.b1 * x - self.a1 * y + self.z2;
        self.z2 = self.b2 * x - self.a2 * y;
        y
    }
}

#[derive(Clone, Debug)]
pub struct LoudnessMeter {
    channels: usize,
    weights: Vec<f64>,
    shelves: Vec<Biquad>,
    high_passes: Vec<Biquad>,
    frames_per_step: usize,
    frames_in_step: usize,
    step_energy: f64,
    steps: Vec<f64>,
    peak: f64,
}

impl LoudnessMeter {
    pub fn new(sample_rate: f64, channels: usize) -> Self {
        let channels = channels.max(1);
        let (shelf, high_pass) = k_weighting(sample_rate);
        Self {
            channels,
            weights: channel_weights(channels),
            shelves: vec![shelf; channels],
            high_passes: vec![high_pass; channels],
            frames_per_step: ((sample_rate / 10.0).round() as usize).max(1),
            frames_in_step: 0,
            step_energy: 0.0,
            steps: Vec::new(),
            peak: 0.0,
        }
    }

    /// Measures interleaved samples; callers hand whole frames, a trailing
    /// partial frame is ignored.
    pub fn feed(&mut self, samples: &[f32]) {
        for frame in samples.chunks_exact(self.channels) {
            let mut energy = 0.0;
            for (channel, &sample) in frame.iter().enumerate() {
                let sample = f64::from(sample);
                let magnitude = sample.abs();
                if magnitude > self.peak {
                    self.peak = magnitude;
                }
                let weighted = self.high_passes[channel].run(self.shelves[channel].run(sample));
                energy += self.weights[channel] * weighted * weighted;
            }
            self.step_energy += energy;
            self.frames_in_step += 1;
            if self.frames_in_step == self.frames_per_step {
                self.steps.push(self.step_energy / self.frames_per_step as f64);
                self.step_energy = 0.0;
                self.frames_in_step = 0;
            }
        }
    }

    /// The gated integrated loudness of everything fed so far. A song shorter
    /// than one 400 ms block counts as one block of what it has.
    pub fn result(&self) -> LoudnessResult {
        let mut blocks = Vec::new();
        if self.steps.len() >= 4 {
            blocks.reserve(self.steps.len() - 3);
            let mut window = self.steps[0] + self.steps[1] + self.steps[2];
            for index in 3..self.steps.len() {
                window += self.steps[index];
                blocks.push(window / 4.0);
                window -= self.steps[index - 3];
            }
        } else {
            let frames = self.steps.len() * self.frames_per_step + self.frames_in_step;
            if frames > 0 {
                let total: f64 = self.steps.iter().sum::<f64>() * self.frames_per_step as f64 + self.step_energy;
                blocks.push(total / frames as f64);
            }
        }
        LoudnessResult { lufs: gated_loudness(&blocks), peak: self.peak }
    }
}

/// The loudness of mean-square block energies through both gates.
fn gated_loudness(blocks: &[f64]) -> Option<f64> {
    let absolute_gate = energy_of_loudness(-70.0);
    let audible: Vec<f64> = blocks.iter().copied().filter(|&b| b > absolute_gate).collect();
    if audible.is_empty() {
        return None;
    }
    let relative_gate = audible.iter().sum::<f64>() / audible.len() as f64 * 0.1;
    let kept: Vec<f64> = audible.into_iter().filter(|&b| b > relative_gate).collect();
    if kept.is_empty() {
        return None;
    }
    Some(loudness_of_energy(kept.iter().sum::<f64>() / kept.len() as f64))
}

fn loudness_of_energy(energy: f64) -> f64 {
    -0.691 + 10.0 * energy.log10()
}

fn energy_of_loudness(lufs: f64) -> f64 {
    10f64.powf((lufs + 0.691) / 10.0)
}

/// The surround weighting of BS.1770: the rear pair of a 5.1 layout
/// (L R C LFE Ls Rs) counts 1.41 and the LFE not at all; every other layout
/// weighs each channel the same.
fn channel_weights(count: usize) -> Vec<f64> {
    if count == 6 {
        vec![1.0, 1.0, 1.0, 0.0, 1.41, 1.41]
    } else {
        vec![1.0; count]
    }
}

/// The two K-weighting stages for any sample rate, derived from the analog
/// prototypes so 44.1 kHz and 96 kHz files are weighted alike. At a rate too
/// low to hold the shelf's corner (under about 3.7 kHz) the shelf would turn
/// unstable, so it passes the signal unchanged.
fn k_weighting(sample_rate: f64) -> (Biquad, Biquad) {
    let shelf_corner = 1681.974450955533;
    if shelf_corner >= sample_rate * 0.45 {
        return (Biquad::new(1.0, 0.0, 0.0, 0.0, 0.0), high_pass(sample_rate));
    }
    let k = (std::f64::consts::PI * shelf_corner / sample_rate).tan();
    let q = 0.7071752369554196;
    let vh = 10f64.powf(3.999843853973347 / 20.0);
    let vb = vh.powf(0.4996667741545416);
    let a0 = 1.0 + k / q + k * k;
    let shelf = Biquad::new(
        (vh + vb * k / q + k * k) / a0,
        2.0 * (k * k - vh) / a0,
        (vh - vb * k / q + k * k) / a0,
        2.0 * (k * k - 1.0) / a0,
        (1.0 - k / q + k * k) / a0,
    );
    (shelf, high_pass(sample_rate))
}

fn high_pass(sample_rate: f64) -> Biquad {
    let k = (std::f64::consts::PI * 38.13547087602444 / sample_rate).tan();
    let q = 0.5003270373238773;
    let a0 = 1.0 + k / q + k * k;
    Biquad::new(1.0, -2.0, 1.0, 2.0 * (k * k - 1.0) / a0, (1.0 - k / q + k * k) / a0)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sine(decibels: f64, seconds: f64, rate: f64, channels: usize, frequency: f64) -> Vec<f32> {
        let amplitude = 10f64.powf(decibels / 20.0);
        let frames = (seconds * rate) as usize;
        let mut samples = vec![0f32; frames * channels];
        for frame in 0..frames {
            let value = (amplitude * (2.0 * std::f64::consts::PI * frequency * frame as f64 / rate).sin()) as f32;
            for channel in 0..channels {
                samples[frame * channels + channel] = value;
            }
        }
        samples
    }

    fn measure(parts: &[Vec<f32>], rate: f64, channels: usize, chunk: usize) -> LoudnessResult {
        let mut meter = LoudnessMeter::new(rate, channels);
        for part in parts {
            for piece in part.chunks(chunk * channels) {
                meter.feed(piece);
            }
        }
        meter.result()
    }

    fn close(value: Option<f64>, expected: f64, tolerance: f64) -> bool {
        value.is_some_and(|v| (v - expected).abs() <= tolerance)
    }

    #[test]
    fn a_stereo_sine_reads_as_its_level_at_every_rate() {
        for rate in [44_100.0, 48_000.0, 96_000.0] {
            let result = measure(&[sine(-23.0, 20.0, rate, 2, 1_000.0)], rate, 2, 4_096);
            assert!(close(result.lufs, -23.0, 0.1), "{rate}: {result:?}");
            assert!((result.peak - 10f64.powf(-23.0 / 20.0)).abs() < 0.001);
        }
    }

    #[test]
    fn a_mono_sine_reads_three_decibels_under_the_same_stereo_sine() {
        let result = measure(&[sine(-20.0, 10.0, 48_000.0, 1, 1_000.0)], 48_000.0, 1, 4_096);
        assert!(close(result.lufs, -23.01, 0.1), "{result:?}");
    }

    #[test]
    fn quiet_passages_under_the_relative_gate_do_not_count() {
        let quiet = sine(-36.0, 10.0, 48_000.0, 2, 1_000.0);
        let loud = sine(-23.0, 60.0, 48_000.0, 2, 1_000.0);
        let result = measure(&[quiet.clone(), loud, quiet], 48_000.0, 2, 4_096);
        assert!(close(result.lufs, -23.0, 0.1), "{result:?}");
    }

    #[test]
    fn passages_under_the_absolute_gate_do_not_count() {
        let silence = sine(-72.0, 20.0, 48_000.0, 2, 1_000.0);
        let loud = sine(-26.0, 20.0, 48_000.0, 2, 1_000.0);
        let result = measure(&[silence.clone(), loud, silence], 48_000.0, 2, 4_096);
        assert!(close(result.lufs, -26.0, 0.1), "{result:?}");
    }

    #[test]
    fn chunk_size_does_not_change_the_measurement() {
        let signal = sine(-18.0, 5.0, 44_100.0, 2, 220.0);
        let whole = measure(&[signal.clone()], 44_100.0, 2, signal.len());
        let pieces = measure(&[signal], 44_100.0, 2, 333);
        assert!((whole.lufs.unwrap() - pieces.lufs.unwrap()).abs() < 1e-9);
    }

    #[test]
    fn silence_has_no_loudness() {
        assert_eq!(measure(&[vec![0.0; 96_000]], 48_000.0, 2, 4_096).lufs, None);
        assert_eq!(LoudnessMeter::new(48_000.0, 2).result().lufs, None);
    }

    #[test]
    fn a_song_shorter_than_a_block_is_still_measured() {
        let result = measure(&[sine(-20.0, 0.2, 48_000.0, 2, 1_000.0)], 48_000.0, 2, 4_096);
        assert!(close(result.lufs, -20.0, 0.3), "{result:?}");
    }

    #[test]
    fn a_rate_too_low_for_the_shelf_still_measures() {
        let result = measure(&[sine(-14.0, 10.0, 1_000.0, 1, 230.0)], 1_000.0, 1, 4_096);
        assert!(close(result.lufs, -17.7, 2.5), "{result:?}");
    }
}
