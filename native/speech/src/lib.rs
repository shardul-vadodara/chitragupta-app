//! What the app calls, from lib/services/speech.dart.

mod decode;
mod resample;

use std::ffi::{CStr, CString, c_char};
use std::path::Path;
use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};

pub use decode::Recording;
use tinyasr::{Models, Transcription, Word};

/// One at a time: each needs some 170 MB, and all the fast cores.
static TURN: Mutex<()> = Mutex::new(());
static DONE: AtomicU32 = AtomicU32::new(0); // thousandths
static STOP: AtomicBool = AtomicBool::new(false);

/// A silence this long (s) begins a new paragraph, once there is a line or so
/// before it. Most of these languages come without full stops.
const PAUSE: f32 = 1.5;
const SHORT: usize = 60;

#[derive(Default)]
struct Text {
    all: String,
    begun: usize,
    end: f32,
}

impl Text {
    fn add(&mut self, words: &[Word]) {
        for w in words {
            if !self.all.is_empty() {
                if w.start - self.end >= PAUSE && self.all[self.begun..].chars().count() >= SHORT {
                    self.all.push_str("\n\n");
                    self.begun = self.all.len();
                } else if !w.join {
                    self.all.push(' ');
                }
            }
            self.all.push_str(w.text.trim());
            self.end = w.end;
        }
    }
}

pub fn transcribe(model: &Path, vad: &Path, audio: &Path, lang: &str, threads: usize) -> Result<String, String> {
    let mut recording = Recording::open(audio)?;
    let mut models = Models::load_file(model, vad).map_err(|e| format!("The language could not be loaded: {e}"))?;
    models.set_threads(threads.clamp(1, 8));
    let mut job = Transcription::new(&models, lang, 0)?;
    let mut text = Text::default();
    let total = recording.length;
    let listen = |job: &mut Transcription, text: &mut Text| -> Result<(), String> {
        while let Some(words) = job.next() {
            text.add(&words);
            if let Some(t) = total {
                DONE.store(((Transcription::position(job) as f64 / t).clamp(0.0, 1.0) * 1000.0) as u32, Ordering::Relaxed);
            }
            if STOP.load(Ordering::Relaxed) {
                return Err("Stopped".into());
            }
        }
        Ok(())
    };
    // Half a second at a time: packets are far shorter.
    let mut pcm = Vec::with_capacity(16000);
    while let Some(piece) = recording.next()? {
        pcm.extend(piece);
        if pcm.len() >= 8000 {
            job.push(&pcm);
            pcm.clear();
            listen(&mut job, &mut text)?;
        }
        if STOP.load(Ordering::Relaxed) {
            return Err("Stopped".into());
        }
    }
    job.push(&pcm);
    job.finish();
    listen(&mut job, &mut text)?;
    Ok(text.all)
}

/// The text in `out`, or if this does not answer 0, what went wrong. Free it
/// with `speech_free`. It takes a while: call it off the main thread.
///
/// # Safety
/// The strings are valid, end in a zero, and `out` can be written to.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn speech_run(model: *const c_char, vad: *const c_char, audio: *const c_char, lang: *const c_char, threads: u32, out: *mut *mut c_char) -> i32 {
    let read = |p: *const c_char| unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned();
    let (model, vad, audio, lang) = (read(model), read(vad), read(audio), read(lang));
    let _turn = TURN.lock().unwrap_or_else(|e| e.into_inner());
    DONE.store(0, Ordering::Relaxed);
    STOP.store(false, Ordering::Relaxed);
    let done = std::panic::catch_unwind(|| transcribe(Path::new(&model), Path::new(&vad), Path::new(&audio), &lang, threads as usize));
    let (code, text) = match done {
        Ok(Ok(t)) => (0, t),
        Ok(Err(e)) => (1, e),
        Err(_) => (2, "This recording could not be transcribed on this device".into()),
    };
    unsafe { *out = CString::new(text.replace('\0', "")).unwrap_or_default().into_raw() };
    code
}

/// # Safety
/// `text` came from `speech_run` and is freed once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn speech_free(text: *mut c_char) {
    if !text.is_null() {
        drop(unsafe { CString::from_raw(text) });
    }
}

/// How far the one now running is, 0 to 1. It stays 0 if the length is unknown.
#[unsafe(no_mangle)]
pub extern "C" fn speech_progress() -> f32 {
    DONE.load(Ordering::Relaxed) as f32 / 1000.0
}

/// Ends the one now running.
#[unsafe(no_mangle)]
pub extern "C" fn speech_stop() {
    STOP.store(true, Ordering::Relaxed);
}

/// The newest kind of language file this can read.
#[unsafe(no_mangle)]
pub extern "C" fn speech_version() -> u32 {
    tinyasr::version()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn word(text: &str, start: f32, end: f32, join: bool) -> Word {
        Word { text: text.into(), start, end, join }
    }

    #[test]
    fn a_long_pause_begins_a_paragraph_but_not_after_a_few_words() {
        let mut t = Text::default();
        t.add(&[word("Yes", 0.0, 0.5, false), word("so", 4.0, 4.5, false), word("so", 4.5, 4.6, true)]);
        assert_eq!(t.all, "Yes soso");
        t.add(&[word(&"x".repeat(60), 5.0, 9.0, false), word("near", 10.0, 10.5, false), word("far", 12.5, 13.0, false)]);
        assert!(t.all.ends_with("x near\n\nfar"));
    }

    #[test]
    fn what_is_no_recording_is_refused() {
        let f = std::env::temp_dir().join("speech_not_audio");
        std::fs::write(&f, "not a recording at all").unwrap();
        assert!(Recording::open(&f).is_err());
        assert!(Recording::open(Path::new("/nowhere")).is_err());
    }
}
