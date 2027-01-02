//! Any sample rate to 16 kHz, a piece at a time.

use std::f64::consts::PI;

const OUT: usize = 16000;
/// Zero crossings of the sinc on each side: more is sharper and slower.
const WIDTH: f64 = 16.0;

fn gcd(a: usize, b: usize) -> usize {
    if b == 0 { a } else { gcd(b, a % b) }
}

pub struct Resampler {
    up: usize,
    down: usize,
    half: usize,
    table: Vec<Vec<f32>>, // the filter, for each place between two samples
    held: Vec<f32>,
    phase: usize,
    at: usize, // in `held`, the sample before the next one out
}

impl Resampler {
    pub fn new(rate: usize) -> Resampler {
        let g = gcd(rate, OUT);
        let (up, down) = (OUT / g, rate / g);
        // Nothing above half the lower rate may pass, or it would fold back as noise.
        let cut = 0.94 * (up as f64 / down as f64).min(1.0);
        let half = (WIDTH / cut).ceil() as usize;
        let table = (0..up)
            .map(|p| {
                let mut row: Vec<f64> = (0..2 * half)
                    .map(|i| {
                        let x = i as f64 - (half - 1) as f64 - p as f64 / up as f64;
                        let s = if x == 0.0 { 1.0 } else { (PI * cut * x).sin() / (PI * cut * x) };
                        let w = (PI * x / (2 * half) as f64).cos();
                        s * w * w
                    })
                    .collect();
                let sum: f64 = row.iter().sum();
                row.iter_mut().for_each(|v| *v /= sum);
                row.into_iter().map(|v| v as f32).collect()
            })
            .collect();
        Resampler { up, down, half, table, held: vec![0.0; half - 1], phase: 0, at: half - 1 }
    }

    pub fn push(&mut self, pcm: &[f32]) -> Vec<f32> {
        if self.up == self.down {
            return pcm.to_vec();
        }
        self.held.extend_from_slice(pcm);
        let mut out = Vec::with_capacity(pcm.len() * self.up / self.down + 2);
        while self.at + self.half < self.held.len() {
            let from = self.at + 1 - self.half;
            let seen = &self.held[from..from + 2 * self.half];
            out.push(seen.iter().zip(&self.table[self.phase]).map(|(a, b)| a * b).sum());
            self.phase += self.down;
            self.at += self.phase / self.up;
            self.phase %= self.up;
        }
        let done = (self.at + 1 - self.half).min(self.held.len());
        self.held.drain(..done);
        self.at -= done;
        out
    }

    /// What the filter still holds.
    pub fn finish(&mut self) -> Vec<f32> {
        if self.up == self.down { Vec::new() } else { self.push(&vec![0.0; self.half]) }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run(rate: usize, hz: f64, step: usize) -> Vec<f32> {
        let tone: Vec<f32> = (0..rate).map(|i| (2.0 * PI * hz * i as f64 / rate as f64).sin() as f32).collect();
        let mut r = Resampler::new(rate);
        let mut out: Vec<f32> = tone.chunks(step).flat_map(|c| r.push(c)).collect();
        out.extend(r.finish());
        out
    }

    #[test]
    fn keeps_speech_and_drops_what_is_too_high() {
        for rate in [8000, 11025, 16000, 22050, 24000, 44100, 48000] {
            let out = run(rate, 1000.0, 997);
            assert!(out.len().abs_diff(16000) < 3, "{rate}: {}", out.len());
            for (i, v) in out.iter().enumerate().take(15000).skip(1000) {
                let want = (2.0 * PI * 1000.0 * i as f64 / 16000.0).sin() as f32;
                assert!((v - want).abs() < 0.01, "{rate} at {i}: {v} {want}");
            }
        }
        assert!(run(48000, 10000.0, 480)[1000..15000].iter().all(|v| v.abs() < 0.01));
        assert_eq!(run(44100, 700.0, 44100), run(44100, 700.0, 13));
    }
}
