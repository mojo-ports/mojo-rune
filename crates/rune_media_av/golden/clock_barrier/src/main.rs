// Golden driver: compiles upstream rune-media-av clock/mod.rs (and its barrier.rs) unmodified via
// #[path] and prints every observable value in a stable text format.
#![allow(dead_code, unused_imports)]

#[path = "../../../../../upstream/src/crates/rune-media-av/src/clock/mod.rs"]
mod clock;

use clock::{BarrierStatus, ClockError, FrameClock, FrameIndex, FrameRate, RationalTime, ReadinessKind, TokenResolution};
use std::time::Duration;

fn st(s: BarrierStatus) -> String {
    match s {
        BarrierStatus::Pending { remaining } => format!("Pending(remaining={remaining})"),
        BarrierStatus::Ready => "Ready".to_string(),
        BarrierStatus::Failed { failed, remaining } => {
            format!("Failed(failed={failed}, remaining={remaining})")
        }
    }
}

fn res(r: TokenResolution) -> String {
    match r {
        TokenResolution::Applied(s) => format!("Applied({})", st(s)),
        TokenResolution::Duplicate(s) => format!("Duplicate({})", st(s)),
        TokenResolution::Stale => "Stale".to_string(),
    }
}

fn rt(t: RationalTime) -> String {
    format!("{}/{}", t.num(), t.den())
}

fn main() {
    // A: realtime drops under load (10 minutes with stalls), both NTSC rates.
    for rate in [FrameRate::NTSC_23_976, FrameRate::NTSC_29_97] {
        println!("A rate={}/{}", rate.num(), rate.den());
        let mut clock = FrameClock::realtime(rate);
        let first = clock.sync_audio_duration(Duration::ZERO).unwrap();
        println!(
            "A first frame={} changed={} dropped={} av={}",
            first.frame.get(),
            first.frame_changed,
            first.dropped_frames,
            rt(first.av_offset)
        );
        let mut elapsed: u64 = 0;
        let mut countdown: u32 = 0;
        let mut i: u64 = 0;
        while elapsed < 600_000 {
            let adv: u64 = if countdown == 0 {
                countdown = 19;
                250
            } else {
                countdown -= 1;
                16
            };
            elapsed = (elapsed + adv).min(600_000);
            let step = clock.sync_audio_duration(Duration::from_millis(elapsed)).unwrap();
            i += 1;
            if i <= 30 || i % 97 == 0 {
                println!(
                    "A step={} ms={} frame={} changed={} dropped={} total={} av={}",
                    i,
                    elapsed,
                    step.frame.get(),
                    step.frame_changed,
                    step.dropped_frames,
                    step.total_dropped_frames,
                    rt(step.av_offset)
                );
            }
        }
        println!(
            "A end steps={} frame={} total_dropped={}",
            i,
            clock.current_frame().get(),
            clock.total_dropped_frames()
        );
    }

    // B: sample-counter sync at 48 kHz, drift check over 10 minutes.
    for (rate, quantum) in [(FrameRate::NTSC_23_976, 1024u64), (FrameRate::NTSC_29_97, 512u64)] {
        println!("B rate={}/{} quantum={}", rate.num(), rate.den(), quantum);
        let mut clock = FrameClock::realtime(rate);
        let total: u64 = 600 * 48000;
        let mut s: u64 = 0;
        let mut i: u64 = 0;
        let mut dropped_sum: u64 = 0;
        while s <= total {
            let step = clock.sync_audio_samples(s, 48000).unwrap();
            dropped_sum += step.dropped_frames;
            i += 1;
            if i % 4000 == 0 {
                println!("B step={} samples={} frame={} av={}", i, s, step.frame.get(), rt(step.av_offset));
            }
            s += quantum;
        }
        let end = clock.sync_audio_samples(total, 48000).unwrap();
        println!(
            "B end frame={} av={} dropped_sum={} total={}",
            end.frame.get(),
            rt(end.av_offset),
            dropped_sum,
            clock.total_dropped_frames()
        );
    }

    // C: stepped zero -> N -> zero round trip.
    let rates = [
        FrameRate::NTSC_23_976,
        FrameRate::NTSC_29_97,
        FrameRate::FPS_24,
        FrameRate::FPS_30,
        FrameRate::FPS_60,
    ];
    for rate in rates {
        let mut clock = FrameClock::stepped(rate);
        let n: usize = 200;
        let mut fwd: Vec<(i64, i128, u128)> = Vec::new();
        let r0 = clock.receipt().unwrap();
        fwd.push((r0.frame().get(), r0.presentation_time().num(), r0.presentation_time().den()));
        for _ in 1..=n {
            let r = clock.step_next().unwrap();
            assert!(clock.presentation_time() == r.presentation_time());
            fwd.push((r.frame().get(), r.presentation_time().num(), r.presentation_time().den()));
        }
        let mut mismatches = 0;
        for k in (0..n).rev() {
            let r = clock.step_prev().unwrap();
            let got = (r.frame().get(), r.presentation_time().num(), r.presentation_time().den());
            if got != fwd[k] {
                mismatches += 1;
            }
        }
        println!(
            "C rate={}/{} n={} mismatches={} end_frame={} end_time={}",
            rate.num(),
            rate.den(),
            n,
            mismatches,
            clock.current_frame().get(),
            rt(clock.presentation_time())
        );
        for k in (0..=n).step_by(50) {
            let (f, num, den) = fwd[k];
            println!("C fwd k={k} frame={f} time={num}/{den}");
        }
    }

    // D: barrier transcript (decoders, images, fonts, duplicates, stale tokens, failures).
    let mut clock = FrameClock::stepped(FrameRate::NTSC_23_976);
    let r = clock.seek_frame(FrameIndex::new(42)).unwrap();
    println!("D seek frame={} time={} gen={}", r.frame().get(), rt(r.presentation_time()), r.generation());
    let kinds = [
        ReadinessKind::VideoDecoder,
        ReadinessKind::VideoDecoder,
        ReadinessKind::Image,
        ReadinessKind::Font,
    ];
    let tokens = clock.register_readiness_many(&kinds).unwrap();
    for t in &tokens {
        println!("D token id={} gen={} frame={} kind={}", t.id(), t.generation(), t.frame().get(), t.kind());
    }
    let b = clock.barrier().unwrap();
    println!(
        "D counts total={} pending={} vd={} img={} font={}",
        b.total_count(),
        b.pending_count(),
        b.pending_by_kind(ReadinessKind::VideoDecoder),
        b.pending_by_kind(ReadinessKind::Image),
        b.pending_by_kind(ReadinessKind::Font)
    );
    let (dec_a, dec_b, img, font) = (tokens[0], tokens[1], tokens[2], tokens[3]);
    println!("D {}", res(clock.mark_ready(dec_a).unwrap()));
    println!("D {}", res(clock.mark_ready(dec_a).unwrap()));
    println!("D {}", res(clock.mark_ready(img).unwrap()));
    println!("D {}", res(clock.mark_ready(dec_b).unwrap()));
    println!("D ready_before_font={}", clock.is_stepped_frame_ready());
    println!("D {}", res(clock.mark_ready(font).unwrap()));
    println!("D ready_after={} status={}", clock.is_stepped_frame_ready(), st(clock.barrier_status().unwrap()));

    let mut c2 = FrameClock::stepped(FrameRate::NTSC_29_97);
    let r10 = c2.seek_frame(FrameIndex::new(10)).unwrap();
    let stale_dec = c2.register_readiness(ReadinessKind::VideoDecoder).unwrap();
    let stale_img = c2.register_readiness(ReadinessKind::Image).unwrap();
    let r11 = c2.step_next().unwrap();
    println!("D stale r10_gen={} r11_frame={} r11_gen={}", r10.generation(), r11.frame().get(), r11.generation());
    let live_dec = c2.register_readiness(ReadinessKind::VideoDecoder).unwrap();
    let live_font = c2.register_readiness(ReadinessKind::Font).unwrap();
    println!("D {}", res(c2.mark_ready(stale_dec).unwrap()));
    println!("D {}", res(c2.mark_failed(stale_img, "cancelled").unwrap()));
    println!("D status={}", st(c2.barrier_status().unwrap()));
    c2.set_rate(FrameRate::FPS_24);
    println!("D rate_changed frame={}", c2.current_frame().get());
    println!("D {}", res(c2.mark_ready(live_dec).unwrap()));
    println!("D {}", res(c2.mark_ready(live_font).unwrap()));

    let mut c3 = FrameClock::stepped(FrameRate::FPS_24);
    let r7 = c3.seek_frame(FrameIndex::new(7)).unwrap();
    let fimg = c3.register_readiness(ReadinessKind::Image).unwrap();
    let ffont = c3.register_readiness(ReadinessKind::Font).unwrap();
    println!("D fail frame={}", r7.frame().get());
    println!("D {}", res(c3.mark_failed(fimg, "corrupt PNG header").unwrap()));
    println!("D finished={}", c3.barrier().unwrap().is_finished());
    println!("D {}", res(c3.mark_ready(ffont).unwrap()));
    let b3 = c3.barrier().unwrap();
    println!("D finished={} ready={}", b3.is_finished(), c3.is_stepped_frame_ready());
    for f in b3.failures() {
        println!("D failure id={} reason={}", f.token().id(), f.reason());
    }

    // E: mode guards and error text.
    let mut rtc = FrameClock::realtime(FrameRate::FPS_30);
    println!("E {}", rtc.seek_frame(FrameIndex::new(1)).unwrap_err());
    println!("E {}", rtc.register_readiness(ReadinessKind::VideoDecoder).unwrap_err());
    println!("E {}", rtc.sync_audio_samples(100, 0).unwrap_err());
    let mut sc = FrameClock::stepped(FrameRate::FPS_30);
    println!("E {}", sc.sync_audio(RationalTime::from_secs(1)).unwrap_err());
    println!("E {}", sc.sync_audio_duration(Duration::from_secs(1)).unwrap_err());
    let _unused: Option<ClockError> = None;
}
