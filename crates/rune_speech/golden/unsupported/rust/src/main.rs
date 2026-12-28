// Rust printer for the golden diff of crates/rune_speech/unsupported.mojo.
// UnsupportedBackend is pub(crate) upstream, so this crate includes the upstream source files
// machine.rs, model.rs and unsupported.rs by path and calls the backend directly.
// Run: CARGO_TARGET_DIR=<scratch> cargo run --release   (in this directory)
#![allow(dead_code)]

#[path = "../../../../../../upstream/src/crates/rune-speech/src/model.rs"]
mod model;
#[path = "../../../../../../upstream/src/crates/rune-speech/src/machine.rs"]
mod machine;
#[path = "../../../../../../upstream/src/crates/rune-speech/src/unsupported.rs"]
mod unsupported;

use machine::SpeechBackend;
use model::{SpeechError, SpeechOptions, UtteranceId};
use std::num::NonZeroU64;
use unsupported::UnsupportedBackend;

struct Lcg(i64);

impl Lcg {
    fn next(&mut self, n: i64) -> i64 {
        self.0 = (self.0 * 1103515245 + 12345) & 0x7FFF_FFFF;
        (self.0 >> 8) % n
    }
}

fn res(r: Result<(), SpeechError>) -> String {
    match r {
        Ok(()) => "ok".to_string(),
        Err(e) => format!("err:{}", e),
    }
}

fn main() {
    let table = ["a", "é", "日", "😀"];
    let backend = UnsupportedBackend;
    for c in 0..1000i64 {
        let mut rng = Lcg(c * 7919 + 17);
        let n = rng.next(40);
        let mut text = String::new();
        let mut chars = 0i64;
        for _ in 0..n {
            text.push_str(table[rng.next(4) as usize]);
            chars += 1;
        }
        let opts = SpeechOptions::new();
        let id = UtteranceId::from_non_zero(NonZeroU64::new(c as u64 + 1).unwrap());
        let speak = res(backend.speak_utterance(id, &text, &opts));
        println!(
            "{c} avail={} voices={} bytes={} chars={} speak={} pause={} resume={}",
            backend.is_available() as i32,
            backend.voices().len(),
            text.len(),
            chars,
            speak,
            res(backend.pause()),
            res(backend.resume()),
        );
        backend.refresh_voices();
        backend.stop();
        backend.shutdown();
    }
}
