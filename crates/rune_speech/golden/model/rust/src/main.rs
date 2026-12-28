// Rust printer for the golden diff of crates/rune_speech (model, machine, lib).
// Drives Speech::fake(FakeSpeech) with the same seeded sequences as ../../golden.mojo.
// Run: CARGO_TARGET_DIR=<scratch> cargo run --release   (in this directory)
use rune_speech::{FakeSpeech, Speech, SpeechError, SpeechEvent, SpeechOptions, SpeechVoice};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;

struct Lcg(i64);

impl Lcg {
    fn next(&mut self, n: i64) -> i64 {
        self.0 = (self.0 * 1103515245 + 12345) & 0x7FFF_FFFF;
        (self.0 >> 8) % n
    }
}

fn b(x: bool) -> &'static str {
    if x { "1" } else { "0" }
}

fn texts() -> Vec<&'static str> {
    vec![
        "",
        "   ",
        "hello world. second sentence.",
        "héllo wörld",
        "日本語 テキスト",
        "a",
        "one two three four five six",
    ]
}

fn event_line(e: &SpeechEvent) -> String {
    let (tag, id) = match e {
        SpeechEvent::VoicesChanged => (0, 0),
        SpeechEvent::Started { id } => (1, id.get()),
        SpeechEvent::Word { id, .. } => (2, id.get()),
        SpeechEvent::Sentence { id, .. } => (3, id.get()),
        SpeechEvent::Paused { id } => (4, id.get()),
        SpeechEvent::Resumed { id } => (5, id.get()),
        SpeechEvent::Finished { id } => (6, id.get()),
        SpeechEvent::Cancelled { id } => (7, id.get()),
        SpeechEvent::Failed { id, .. } => (8, id.get()),
        _ => panic!("unknown event"),
    };
    let (s, t) = match e {
        SpeechEvent::Word { byte_range, .. } | SpeechEvent::Sentence { byte_range, .. } => {
            (byte_range.start, byte_range.end)
        }
        _ => (0, 0),
    };
    let (etag, emsg) = match e {
        SpeechEvent::Failed { error, .. } => match error {
            SpeechError::Unsupported => (0, String::new()),
            SpeechError::Unavailable(m) => (1, m.clone()),
            SpeechError::InvalidInput(m) => (2, m.clone()),
            SpeechError::Backend(m) => (3, m.clone()),
            _ => panic!("unknown error"),
        },
        _ => (-1, "-".to_string()),
    };
    format!("e {tag} {id} {s} {t} {etag} {emsg}")
}

fn main() {
    let texts = texts();
    for c in 0..1000i64 {
        let mut rng = Lcg(c * 7919 + 17);
        let fake = FakeSpeech::new();
        let speech = Speech::fake(&fake);
        let wakes = Arc::new(AtomicUsize::new(0));
        let w2 = wakes.clone();
        speech.set_waker(Arc::new(move || {
            w2.fetch_add(1, Ordering::SeqCst);
        }));
        let mut ids = Vec::new();
        for k in 0..30 {
            let op = rng.next(15);
            let mut line = format!("c {c} k {k} op {op}");
            match op {
                0 | 1 => {
                    let text = texts[rng.next(texts.len() as i64) as usize];
                    let id = if op == 0 {
                        speech.speak(text, &SpeechOptions::new())
                    } else {
                        speech.enqueue(text, &SpeechOptions::new())
                    };
                    ids.push(id);
                    line += &format!(" r {}", id.get());
                }
                2 => speech.pause(),
                3 => speech.resume(),
                4 => speech.stop(),
                5 => {
                    if !ids.is_empty() {
                        let idx = rng.next(ids.len() as i64) as usize;
                        line += &format!(" r {}", b(speech.cancel(ids[idx])));
                    } else {
                        line += " r -";
                    }
                }
                6 => line += &format!(" r {}", b(fake.emit_started())),
                7 | 8 => {
                    let s = rng.next(15) as usize;
                    let t = rng.next(15) as usize;
                    let ok = if op == 8 { fake.emit_sentence(s..t) } else { fake.emit_word(s..t) };
                    line += &format!(" r {}", b(ok));
                }
                9 => line += &format!(" r {}", b(fake.finish_active())),
                10 => {
                    let which = rng.next(4);
                    let err = match which {
                        0 => SpeechError::Unsupported,
                        1 => SpeechError::Unavailable("x".into()),
                        2 => SpeechError::InvalidInput("y".into()),
                        _ => SpeechError::Backend("z".into()),
                    };
                    line += &format!(" r {}", b(fake.fail_active(err)));
                }
                11 => fake.set_available(rng.next(2) == 0),
                12 => {
                    let nv = rng.next(3);
                    let voices: Vec<SpeechVoice> = (0..nv)
                        .map(|v| SpeechVoice::new(format!("v{v}"), format!("Voice {v}"), "en-US"))
                        .collect();
                    fake.set_voices(voices);
                }
                13 => speech.refresh_voices(),
                _ => line += &format!(" r {}", b(speech.is_available())),
            }
            println!("{line}");
            for e in speech.take_events() {
                println!("{}", event_line(&e));
            }
            let st = match speech.state() {
                rune_speech::SpeechState::Idle => 0,
                rune_speech::SpeechState::Speaking => 1,
                rune_speech::SpeechState::Paused => 2,
                _ => panic!("unknown state"),
            };
            let act = speech.active_utterance().map_or(0, |i| i.get());
            println!(
                "s {st} {act} {} {} {} {}",
                speech.queued_count(),
                wakes.load(Ordering::SeqCst),
                fake.spoken().len(),
                fake.stop_count()
            );
            match speech.active_word() {
                Some((i, r)) => println!("w {} {} {}", i.get(), r.start, r.end),
                None => println!("w -"),
            }
            match speech.active_sentence() {
                Some((i, r)) => println!("t {} {} {}", i.get(), r.start, r.end),
                None => println!("t -"),
            }
        }
        drop(speech);
        println!("end {c} {}", wakes.load(Ordering::SeqCst));
    }
    options_section();
}

fn options_section() {
    let voices = ["", "en-US", "ja-JP"];
    let mut rng = Lcg(4242);
    for i in 0..1000 {
        let v = voices[rng.next(3) as usize];
        let l = voices[rng.next(3) as usize];
        let r = fval(&mut rng);
        let p = fval(&mut rng);
        let vol = fval(&mut rng);
        let o = SpeechOptions::new().voice(v).language(l).rate(r).pitch(p).volume(vol);
        println!(
            "o {i} {} {} {} {} {}",
            o.voice_id().unwrap_or("-"),
            o.language_tag().unwrap_or("-"),
            o.rate_value().to_bits(),
            o.pitch_value().to_bits(),
            o.volume_value().to_bits()
        );
    }
}

fn fval(rng: &mut Lcg) -> f32 {
    let k = rng.next(24);
    match k {
        0 => f32::NAN,
        1 => f32::INFINITY,
        2 => f32::NEG_INFINITY,
        _ => (rng.next(1 << 20) - (1 << 19)) as f32 / (1 << 17) as f32,
    }
}
