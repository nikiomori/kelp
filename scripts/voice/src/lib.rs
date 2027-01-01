//! The voice's C interface (include/KelpVoice.h). TinyASR has one of its own, which only has to end up in the library.
use pokka_core::audio::{StreamSilenceTrimmer, short_chunk_silence_samples};
use pokka_core::{
    DEFAULT_FADE_SAMPLES, DEFAULT_MAX_PAUSE_SAMPLES, GenParams, PokkaFrontend, Runtime, SilenceStopMonitor,
    chunking, default_chunk_max_steps, filter_silence_stop,
};
use std::ffi::{CStr, c_char, c_void};
use std::panic::{AssertUnwindSafe, catch_unwind};
use tinyasr as _;

pub struct Mouth {
    runtime: Runtime,
    words: PokkaFrontend,
}

/// Takes the next samples (24 kHz, mono). False ends the speech.
type Emit = extern "C" fn(*mut c_void, *const f32, usize) -> bool;

fn tell(error: &str, buffer: *mut c_char, length: usize) {
    if buffer.is_null() || length == 0 {
        return;
    }
    let count = error.len().min(length - 1);
    // SAFETY: the caller gives `length` bytes at `buffer`, and `count` + 1 is at most that.
    unsafe {
        std::ptr::copy_nonoverlapping(error.as_ptr(), buffer.cast(), count);
        *buffer.add(count) = 0;
    }
}

/// SAFETY: `text` is null or a C string that lives through the call.
unsafe fn string<'a>(text: *const c_char) -> Result<&'a str, String> {
    if text.is_null() {
        return Err("no text".into());
    }
    unsafe { CStr::from_ptr(text) }.to_str().map_err(|e| e.to_string())
}

/// What `work` gives, or nil with the reason in `buffer`. A panic stays in here.
fn guarded<T>(buffer: *mut c_char, length: usize, work: impl FnOnce() -> Result<T, String>) -> Option<T> {
    match catch_unwind(AssertUnwindSafe(work)) {
        Ok(Ok(made)) => Some(made),
        Ok(Err(why)) => {
            tell(&why, buffer, length);
            None
        }
        Err(_) => {
            tell("the voice broke off", buffer, length);
            None
        }
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn kelp_mouth_load(folder: *const c_char, error: *mut c_char, length: usize) -> *mut Mouth {
    guarded(error, length, || {
        let folder = unsafe { string(folder)? };
        Ok(Mouth { runtime: Runtime::new(folder, true, "cpu")?, words: PokkaFrontend::from_bundle_dir(folder)? })
    })
    .map_or(std::ptr::null_mut(), |mouth| Box::into_raw(Box::new(mouth)))
}

#[unsafe(no_mangle)]
pub extern "C" fn kelp_mouth_free(mouth: *mut Mouth) {
    if !mouth.is_null() {
        // SAFETY: it came from `kelp_mouth_load`, and the caller is done with it.
        drop(unsafe { Box::from_raw(mouth) });
    }
}

impl Mouth {
    /// Japanese comes in kana, as it is read: what this library has for Chinese it lacks for Japanese.
    /// Limit: without the accents of words, which only a dictionary for speech knows.
    fn tokens(&self, text: &str, language: &str, variety: Option<&str>) -> Vec<u32> {
        if language != "ja" {
            return self.words.encode(language, text, variety);
        }
        let kana = |c: char| match c {
            'ぁ'..='ゖ' => char::from_u32(c as u32 + 96).unwrap_or(c),
            _ => c,
        };
        let read = |part: &str| Ok::<_, String>(vec![(part.into(), part.chars().map(|c| format!("<ja:{}>", kana(c))).collect())]);
        self.words.encode_japanese(text, read).unwrap_or_default()
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn kelp_mouth_say(
    mouth: *const Mouth,
    text: *const c_char,
    language: *const c_char,
    voice: *const c_char,
    user: *mut c_void,
    emit: Emit,
    error: *mut c_char,
    length: usize,
) -> bool {
    guarded(error, length, || {
        let Some(mouth) = (unsafe { mouth.as_ref() }) else { return Err("no voice".into()) };
        let (text, language, voice) = unsafe { (string(text)?, string(language)?, string(voice)?) };
        let variety = (language == "en").then_some("en-US");
        let (_, timbre) = mouth.runtime.resolve_voice(voice, variety)?;
        let count = |part: &str| Ok::<usize, String>(mouth.tokens(part, language, variety).len());
        let parts = chunking::split_chunks(text, chunking::default_max_tokens(language), true, 25, false, count)?;
        let mut goes_on = true;
        for (index, part) in parts.iter().enumerate() {
            let tokens = mouth.tokens(&part.text, language, variety);
            if tokens.is_empty() || !goes_on {
                continue;
            }
            let how = GenParams {
                temp: 0.25,
                // Measured: after one short Chinese sentence in eight it went on with sounds of its own.
                eos_threshold: if language == "zh" { -5.5 } else { -4.0 },
                max_steps: default_chunk_max_steps(tokens.len()),
                seed: 470 + index as u64,
                ..GenParams::default()
            };
            let mut trimmer = StreamSilenceTrimmer::with_max_pause(DEFAULT_FADE_SAMPLES, Some(DEFAULT_MAX_PAUSE_SAMPLES));
            let mut silence = short_chunk_silence_samples(&part.text, tokens.len()).map(SilenceStopMonitor::new);
            mouth.runtime.stream(&tokens, timbre, &how, |samples| {
                let (kept, more) = filter_silence_stop(&mut silence, samples);
                if let Some(ready) = trimmer.push(kept) {
                    goes_on = emit(user, ready.as_ptr(), ready.len());
                }
                more && goes_on
            })?;
            if goes_on && let Some(rest) = trimmer.finish() {
                goes_on = emit(user, rest.as_ptr(), rest.len());
            }
        }
        Ok(())
    })
    .is_some()
}
