//! Microphone capture as 16 kHz mono, and WAV files for tests and the command line.

use crate::engine::Msg;
use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use std::f64::consts::PI;
use std::sync::mpsc::Sender;

pub const RATE: u32 = 16_000;

/// Streaming windowed-sinc resampler to 16 kHz.
pub struct Resampler {
    step: f64,
    position: f64,
    buffer: Vec<f32>,
}

const TAPS: usize = 16;

impl Resampler {
    pub fn new(from: u32) -> Self {
        Resampler { step: from as f64 / RATE as f64, position: TAPS as f64, buffer: vec![0.0; TAPS] }
    }

    pub fn push(&mut self, input: &[f32]) -> Vec<f32> {
        if self.step == 1.0 {
            return input.to_vec();
        }
        self.buffer.extend_from_slice(input);
        // Below the new Nyquist frequency when going down.
        let cutoff = (1.0 / self.step).min(1.0) * 0.95;
        let half = TAPS as f64;
        let mut output = vec![];
        while self.position + half < self.buffer.len() as f64 {
            let from = (self.position - half).ceil() as usize;
            let to = (self.position + half).floor() as usize;
            let mut sum = 0.0;
            for i in from..=to.min(self.buffer.len() - 1) {
                let x = i as f64 - self.position;
                let sinc = if x == 0.0 { cutoff } else { (PI * cutoff * x).sin() / (PI * x) };
                let window = 0.5 + 0.5 * (PI * x / half).cos();
                sum += self.buffer[i] as f64 * sinc * window;
            }
            output.push(sum as f32);
            self.position += self.step;
        }
        let used = (self.position as usize).saturating_sub(TAPS).min(self.buffer.len());
        self.buffer.drain(..used);
        self.position -= used as f64;
        output
    }
}

/// Reads a 16-bit PCM or 32-bit float WAV file.
pub fn read_wav(path: &str) -> Result<Vec<f32>, String> {
    let bytes = std::fs::read(path).map_err(|e| format!("{path}: {e}"))?;
    let bad = || format!("{path}: not a 16-bit or float WAV file");
    if bytes.len() < 12 || &bytes[..4] != b"RIFF" || &bytes[8..12] != b"WAVE" {
        return Err(bad());
    }
    let (mut at, mut format) = (12, None);
    while at + 8 <= bytes.len() {
        let size = u32::from_le_bytes(bytes[at + 4..at + 8].try_into().unwrap()) as usize;
        let body = &bytes[at + 8..(at + 8 + size).min(bytes.len())];
        if &bytes[at..at + 4] == b"fmt " && body.len() >= 16 {
            let channels = u16::from_le_bytes([body[2], body[3]]) as usize;
            let rate = u32::from_le_bytes(body[4..8].try_into().unwrap());
            format = Some((channels, rate, u16::from_le_bytes([body[14], body[15]])));
        } else if &bytes[at..at + 4] == b"data" {
            let (channels, rate, bits) = format.ok_or_else(bad)?;
            let samples: Vec<f32> = match bits {
                16 => body.chunks_exact(2).map(|b| i16::from_le_bytes([b[0], b[1]]) as f32 / 32768.0).collect(),
                32 => body.chunks_exact(4).map(|b| f32::from_le_bytes([b[0], b[1], b[2], b[3]])).collect(),
                _ => return Err(bad()),
            };
            return Ok(Resampler::new(rate).push(&mono(&samples, channels.max(1))));
        }
        at += 8 + size + size % 2;
    }
    Err(bad())
}

fn mono(samples: &[f32], channels: usize) -> Vec<f32> {
    samples.chunks_exact(channels).map(|frame| frame.iter().sum::<f32>() / channels as f32).collect()
}

/// Sends audio to the engine until dropped.
pub struct Recorder {
    _stream: Option<cpal::Stream>,
    stop: std::sync::Arc<std::sync::atomic::AtomicBool>,
}

impl Drop for Recorder {
    fn drop(&mut self) {
        self.stop.store(true, std::sync::atomic::Ordering::SeqCst);
    }
}

impl Recorder {
    /// `GOOYA_AUDIO` names a WAV file to play in place of the microphone, for tests on machines without one.
    pub fn start(to: Sender<Msg>) -> Result<Recorder, String> {
        let stop = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
        if let Ok(path) = std::env::var("GOOYA_AUDIO") {
            let (samples, stopped) = (read_wav(&path)?, stop.clone());
            std::thread::spawn(move || {
                for chunk in samples.chunks(1600) {
                    if stopped.load(std::sync::atomic::Ordering::SeqCst) || to.send(Msg::Audio(chunk.to_vec())).is_err() {
                        break;
                    }
                    std::thread::sleep(std::time::Duration::from_millis(100));
                }
            });
            return Ok(Recorder { _stream: None, stop });
        }
        let none = || "No microphone input available.".to_string();
        let device = cpal::default_host().default_input_device().ok_or_else(none)?;
        let config = device.default_input_config().map_err(|e| e.to_string())?;
        let channels = config.channels() as usize;
        let mut resampler = Resampler::new(config.sample_rate().0);
        let mut send = move |samples: Vec<f32>| {
            let chunk = resampler.push(&mono(&samples, channels));
            if !chunk.is_empty() {
                let _ = to.send(Msg::Audio(chunk));
            }
        };
        let fail = |e| eprintln!("Microphone: {e}");
        let stream = match config.sample_format() {
            cpal::SampleFormat::F32 => {
                device.build_input_stream(&config.into(), move |d: &[f32], _: &_| send(d.to_vec()), fail, None)
            }
            cpal::SampleFormat::I16 => device.build_input_stream(
                &config.into(),
                move |d: &[i16], _: &_| send(d.iter().map(|&s| s as f32 / 32768.0).collect()),
                fail,
                None,
            ),
            cpal::SampleFormat::U16 => device.build_input_stream(
                &config.into(),
                move |d: &[u16], _: &_| send(d.iter().map(|&s| (s as f32 - 32768.0) / 32768.0).collect()),
                fail,
                None,
            ),
            other => return Err(format!("Unsupported microphone format: {other}")),
        }
        .map_err(|e| e.to_string())?;
        stream.play().map_err(|e| e.to_string())?;
        Ok(Recorder { _stream: Some(stream), stop })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resampling_keeps_length_and_level_across_chunks() {
        let tone: Vec<f32> = (0..48_000).map(|i| (2.0 * PI * 440.0 * i as f64 / 48_000.0).sin() as f32).collect();
        let mut resampler = Resampler::new(48_000);
        let out: Vec<f32> = tone.chunks(481).flat_map(|c| resampler.push(c)).collect();
        assert!((out.len() as i64 - 16_000).abs() < 20, "{}", out.len());
        let peak = out[100..15_000].iter().fold(0.0f32, |a, b| a.max(b.abs()));
        assert!((peak - 1.0).abs() < 0.05, "{peak}");
    }
}
