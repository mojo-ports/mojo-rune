// Golden driver: compiles upstream gain.rs and rate.rs unmodified (via #[path]) and prints
// f32 results as raw bits so the Mojo port can be diffed exactly.
#![allow(dead_code, unused_imports)]

#[path = "../../../../../upstream/src/crates/rune-media-av/src/audio/clip/gain.rs"]
mod gain;
#[path = "../../../../../upstream/src/crates/rune-media-av/src/audio/clip/rate.rs"]
mod rate;

use gain::{GainEnvelope, GainTransition};
use rate::{RationalPhase, compute_step_rational, gcd_u128, MIN_RATE, MAX_RATE};
use std::time::Duration;

fn bits(x: f32) -> String {
    format!("{:08x}", x.to_bits())
}

fn dump_buf(label: &str, buf: &[f32]) {
    let s: Vec<String> = buf.iter().map(|x| bits(*x)).collect();
    println!("{label} {}", s.join(" "));
}

fn probe(label: &str, env: &GainEnvelope, heards: &[u64]) {
    let mut line = format!("{label} vol={} muted={}", bits(env.volume()), env.muted());
    for h in heards {
        line.push_str(&format!(" h{h}:e={} f={}", bits(env.envelope_gain_at(*h)), bits(env.effective_gain_at(*h))));
    }
    println!("{line}");
}

fn render(label: &str, env: &GainEnvelope, start: u64, frames: usize, channels: usize) {
    let mut buf = vec![1.0f32; frames * channels];
    env.apply_frames(&mut buf, start, frames, channels);
    dump_buf(label, &buf);
}

fn main() {
    let sr = 48_000u32;
    println!("consts min={} max={}", bits(MIN_RATE), bits(MAX_RATE));

    // A/B: construction and clamping
    for (v, m) in [(0.5f32, false), (1.0, true), (f32::NAN, false), (2.0, false), (-1.0, false), (f32::INFINITY, true)] {
        let env = GainEnvelope::new(v, m);
        probe(&format!("new({v},{m})"), &env, &[0, 10]);
    }

    // C: linear fade out 5 ms, then probes and render across boundary
    let mut env = GainEnvelope::new(1.0, false);
    env.queue_volume(0.0, GainTransition::Linear(Duration::from_millis(5)), false, 0);
    env.apply_pending(0, sr);
    probe("C-pending", &env, &[0, 1, 100, 239, 240, 241, 300, 1000]);
    render("C-render0", &env, 0, 600, 2);
    render("C-render1", &env, 600, 600, 2);

    // D: exponential 0.8 -> 0.1 over 10 ms, rendered in chunks
    let mut env = GainEnvelope::new(0.8, false);
    env.queue_volume(0.1, GainTransition::Exponential(Duration::from_millis(10)), false, 0);
    env.apply_pending(0, sr);
    probe("D", &env, &[0, 50, 200, 480, 481, 1000]);
    render("D-a", &env, 0, 256, 2);
    render("D-b", &env, 256, 256, 2);
    render("D-c", &env, 512, 512, 2);

    // E: exponential to zero (floor path)
    let mut env = GainEnvelope::new(0.6, false);
    env.queue_volume(0.0, GainTransition::Exponential(Duration::from_millis(3)), false, 0);
    env.apply_pending(0, sr);
    render("E", &env, 0, 400, 1);

    // F: target (RC) decay tau 20 ms, rendered in chunks, plus long tail
    let mut env = GainEnvelope::new(1.0, false);
    env.queue_volume(0.2, GainTransition::Target(Duration::from_millis(20)), false, 0);
    env.apply_pending(0, sr);
    probe("F", &env, &[0, 960, 4800, 20000]);
    render("F-a", &env, 0, 512, 2);
    render("F-b", &env, 512, 4096, 2);
    render("F-c", &env, 4608, 2000, 2);

    // G: immediate snap
    let mut env = GainEnvelope::new(0.2, false);
    env.queue_volume(0.3, GainTransition::Linear(Duration::from_millis(10)), true, 0);
    probe("G", &env, &[0, 5]);
    render("G", &env, 0, 16, 2);

    // H: mute out and back in, with rendering across
    let mut env = GainEnvelope::new(0.9, false);
    env.queue_muted(true, Duration::from_millis(5), false, 0);
    env.apply_pending(0, sr);
    probe("H1", &env, &[0, 120, 240, 500]);
    render("H1", &env, 0, 600, 2);
    env.queue_muted(false, Duration::from_millis(5), false, 700);
    env.apply_pending(700, sr);
    probe("H2", &env, &[700, 800, 940, 1000]);
    render("H2", &env, 700, 600, 2);

    // I: volume ramp while muted advances silently
    let mut env = GainEnvelope::new(1.0, true);
    env.queue_volume(0.25, GainTransition::Linear(Duration::from_millis(10)), false, 0);
    env.apply_pending(0, sr);
    render("I-muted", &env, 0, 1000, 2);
    env.queue_muted(false, Duration::from_millis(5), false, 1000);
    env.apply_pending(1000, sr);
    render("I-unmute", &env, 1000, 800, 2);

    // J: rebase during a Target fade, then render
    let mut env = GainEnvelope::new(1.0, false);
    env.queue_volume(0.0, GainTransition::Target(Duration::from_millis(4)), false, 0);
    env.apply_pending(0, sr);
    render("J-pre", &env, 0, 300, 2);
    env.rebase_to_zero_from(300, sr);
    probe("J-post", &env, &[0, 1, 50, 200]);
    render("J-post", &env, 0, 400, 2);

    // K: prune then query
    let mut env = GainEnvelope::new(0.4, false);
    env.queue_volume(0.9, GainTransition::Linear(Duration::from_millis(2)), false, 0);
    env.apply_pending(0, sr);
    env.queue_volume(0.1, GainTransition::Linear(Duration::from_millis(2)), false, 500);
    env.apply_pending(500, sr);
    env.prune_before(400);
    probe("K", &env, &[400, 500, 600, 700]);
    render("K", &env, 400, 400, 2);

    // L: snap_to_target after pending ramps
    let mut env = GainEnvelope::new(0.4, false);
    env.queue_volume(0.7, GainTransition::Linear(Duration::from_millis(2)), false, 0);
    env.snap_to_target();
    probe("L", &env, &[0, 10]);

    // M: zero-length and zero-rate transitions
    let mut env = GainEnvelope::new(0.5, false);
    env.queue_volume(0.5, GainTransition::Linear(Duration::ZERO), false, 0);
    env.queue_volume(0.25, GainTransition::Target(Duration::ZERO), false, 0);
    env.apply_pending(0, sr);
    probe("M1", &env, &[0, 10]);
    env.queue_volume(0.75, GainTransition::Exponential(Duration::from_millis(1)), false, 10);
    env.apply_pending(10, 0);
    probe("M2-sr0", &env, &[10, 11, 50]);
    render("M2", &env, 10, 64, 1);

    // N: sub-millisecond and non-round durations at 44.1 kHz
    let mut env = GainEnvelope::new(0.0, false);
    env.queue_volume(1.0, GainTransition::Linear(Duration::from_nanos(333_333)), false, 0);
    env.apply_pending(0, 44_100);
    render("N", &env, 0, 64, 1);
    let mut env = GainEnvelope::new(0.5, false);
    env.queue_volume(0.125, GainTransition::Target(Duration::from_micros(1500)), false, 0);
    env.apply_pending(0, 44_100);
    render("N2", &env, 0, 300, 1);

    // R: step rational
    for (cr, orate, r) in [
        (44_100u32, 48_000u32, 1.0f32), (48_000, 44_100, 0.5), (22_050, 96_000, 2.5),
        (44_100, 48_000, 0.01), (8_000, 192_000, 64.0), (44_100, 48_000, 1.337),
        (96_000, 0, 1.0), (44_100, 48_000, 100.0), (44_100, 48_000, 0.0), (44_100, 48_000, 3.3),
    ] {
        let (n, d) = compute_step_rational(cr, orate, r);
        println!("step {cr} {orate} {} -> {n}/{d}", bits(r));
    }

    // P: RationalPhase::reduced including wide (>u64) denominators
    let cases: [(u128, u128); 6] = [
        (0, 7),
        (6, 4),
        (12345, 1 << 40),
        (987654321987654321u128, 1000000000000000000u128),
        (12345678901234567890123u128, (1u128 << 100) + 7),
        ((1u128 << 90) + 3, (1u128 << 95) + 11),
    ];
    for (n, d) in cases {
        let p = RationalPhase::reduced(n, d);
        println!("phase {n}/{d} -> {}/{}", p.num, p.den);
    }
    println!("gcd {}", gcd_u128(0, 0));
    println!("gcd {}", gcd_u128(1u128 << 100, 1u128 << 60));
}
