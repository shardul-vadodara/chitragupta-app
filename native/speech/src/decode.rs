//! A recording's sound, as 16 kHz mono, whatever file it is in.

use std::fs::File;
use std::path::Path;

use ropus::{Channels, DecodeMode, Decoder};
use symphonia::core::codecs::audio::well_known::CODEC_ID_OPUS;
use symphonia::core::codecs::audio::AudioDecoder;
use symphonia::core::errors::Error;
use symphonia::core::formats::probe::Hint;
use symphonia::core::formats::{FormatReader, TrackType};
use symphonia::core::io::MediaSourceStream;

use crate::resample::Resampler;

enum Codec {
    Opus(Box<Decoder>),
    Other(Box<dyn AudioDecoder>),
}

pub struct Recording {
    format: Box<dyn FormatReader>,
    track: u32,
    codec: Codec,
    resampler: Option<(u32, Resampler)>,
    buffer: Vec<f32>,
    ended: bool,
    heard: bool,
    /// Its length in seconds, where the file says.
    pub length: Option<f64>,
}

const UNREADABLE: &str = "This kind of recording cannot be read on this device";

impl Recording {
    pub fn open(path: &Path) -> Result<Recording, String> {
        let file = File::open(path).map_err(|e| format!("The recording could not be opened: {e}"))?;
        // No hint: names are not always right, and the contents say what it is.
        let format = symphonia::default::get_probe()
            .probe(&Hint::new(), MediaSourceStream::new(Box::new(file), Default::default()), Default::default(), Default::default())
            .map_err(|_| UNREADABLE)?;
        let t = format.default_track(TrackType::Audio).ok_or("There is no sound in this file")?;
        let params = t.codec_params.as_ref().and_then(|p| p.audio()).ok_or(UNREADABLE)?;
        let codec = if params.codec == CODEC_ID_OPUS {
            Codec::Opus(Box::new(Decoder::new(16000, Channels::Mono).map_err(|_| UNREADABLE)?))
        } else {
            Codec::Other(symphonia::default::get_codecs().make_audio_decoder(params, &Default::default()).map_err(|_| UNREADABLE)?)
        };
        let length = match (t.num_frames, params.sample_rate) {
            (Some(n), Some(rate)) if n > 0 && rate > 0 => Some(n as f64 / rate as f64),
            _ => None,
        };
        let track = t.id;
        Ok(Recording { format, track, codec, resampler: None, buffer: Vec::new(), ended: false, heard: false, length })
    }

    /// The next piece, or None at the end. A damaged piece is passed over.
    pub fn next(&mut self) -> Result<Option<Vec<f32>>, String> {
        while !self.ended {
            let packet = match self.format.next_packet() {
                Ok(Some(p)) => p,
                // A recording cut short, as by a flat battery, still has what came before.
                Ok(None) | Err(Error::IoError(_)) | Err(Error::DecodeError(_)) | Err(Error::ResetRequired) => break,
                Err(_) => break,
            };
            if packet.track_id != self.track {
                continue;
            }
            let pcm = match &mut self.codec {
                Codec::Opus(d) => {
                    self.buffer.resize(1920, 0.0); // 120 ms, the longest there is
                    match d.decode_float(&packet.data, &mut self.buffer, DecodeMode::Normal) {
                        Ok(n) => self.buffer[..n].to_vec(),
                        Err(_) => continue,
                    }
                }
                Codec::Other(d) => {
                    let sound = match d.decode(&packet) {
                        Ok(s) => s,
                        Err(Error::DecodeError(_)) | Err(Error::IoError(_)) => continue,
                        Err(_) => break,
                    };
                    let (rate, channels) = (sound.spec().rate(), sound.spec().channels().count().max(1));
                    self.buffer.resize(sound.samples_interleaved(), 0.0);
                    sound.copy_to_slice_interleaved(&mut self.buffer);
                    let mono: Vec<f32> = self.buffer.chunks_exact(channels).map(|c| c.iter().sum::<f32>() / channels as f32).collect();
                    let mut out = Vec::new();
                    if self.resampler.as_ref().is_none_or(|r| r.0 != rate) {
                        if let Some((_, mut old)) = self.resampler.take() {
                            out = old.finish();
                        }
                        self.resampler = Some((rate, Resampler::new(rate as usize)));
                    }
                    out.extend(self.resampler.as_mut().unwrap().1.push(&mono));
                    out
                }
            };
            if !pcm.is_empty() {
                self.heard = true;
                return Ok(Some(pcm));
            }
        }
        if !self.ended {
            self.ended = true;
            if !self.heard {
                return Err(UNREADABLE.into());
            }
            if let Some((_, r)) = &mut self.resampler {
                return Ok(Some(r.finish()));
            }
        }
        Ok(None)
    }
}
