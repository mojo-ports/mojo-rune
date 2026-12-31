// Golden driver: run.sh copies upstream audio/machine.rs, audio/machine/rewind.rs and
// audio/types.rs unmodified into src/audio/ and replays one deterministic event trace through
// `step`, printing the phase, the derived clock values and the effects after every event. The
// Mojo port (audio_machine_golden.mojo) prints the same lines; run.sh diffs the two outputs.
// rune_core (Instant, Effects) comes from rune_core_stub/; audio/mod.rs is audio_mod.rs. Not
// covered: the Arc<dyn Fn> callback alias (not ported), CoreAudio, and the worker threads.
#![allow(dead_code, unused_imports)]

mod clock {
    use std::time::Duration;

    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub struct AudioPosition;

    impl AudioPosition {
        pub fn new_raw(_heard: u64, _accepted: u64, _rate: u32, _queued: u64, _latency: Duration) -> Self {
            AudioPosition
        }
    }

    /// Copy of upstream rune-media-surface clock/rational.rs frames_to_duration.
    pub fn frames_to_duration(frames: u64, sample_rate: u32) -> Duration {
        if sample_rate == 0 || frames == 0 {
            return Duration::ZERO;
        }
        let rate = u128::from(sample_rate);
        let f = u128::from(frames);
        let secs = f / rate;
        let rem = f % rate;
        let nanos = (rem * 1_000_000_000) / rate;
        Duration::new(secs.min(u128::from(u64::MAX)) as u64, nanos as u32)
    }
}

mod audio;

use audio::AudioEvent;
use audio::machine::{self, Effect, Event, PendingDevice, Phase};
use rune_core::machine::Effects;
use rune_core::time::Instant;

struct Rng(u64);

impl Rng {
    fn below(&mut self, n: u64) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        (self.0 >> 16) % n
    }
}

fn b(x: bool) -> &'static str {
    if x { "1" } else { "0" }
}

fn pend(p: &Option<PendingDevice>) -> String {
    match p {
        None => "-".to_string(),
        Some(PendingDevice::FlushOnly) => "F".to_string(),
        Some(PendingDevice::PauseRewind { total_written, heard_floor }) => {
            format!("R{}/{}", total_written, heard_floor)
        }
    }
}

fn dump(p: &Phase) -> String {
    match p {
        Phase::Paused { heard, resume_draining, pending } => {
            format!("Paused h={} rd={} p={}", heard, b(*resume_draining), pend(pending))
        }
        Phase::Playing { heard, written, segment_base, latency, anchor_at, anchor_heard, started, underrun, pending } => {
            format!(
                "Playing h={} w={} sb={} l={} at={} ah={} st={} ur={} p={}",
                heard, written, segment_base, latency, anchor_at.0, anchor_heard, b(*started), b(*underrun), pend(pending)
            )
        }
        Phase::Draining { heard, written, segment_base, latency, anchor_at, anchor_heard, drain_progress, pending } => {
            let dp = match drain_progress {
                None => "-".to_string(),
                Some((best, since)) => format!("{}@{}", best, since.0),
            };
            format!(
                "Draining h={} w={} sb={} l={} at={} ah={} dp={} p={}",
                heard, written, segment_base, latency, anchor_at.0, anchor_heard, dp, pend(pending)
            )
        }
        Phase::Interrupted { heard, total_written, resume_draining, pending } => {
            format!("Interrupted h={} tw={} rd={} p={}", heard, total_written, b(*resume_draining), pend(pending))
        }
        Phase::Ended { heard } => format!("Ended h={}", heard),
        Phase::DeviceLost { heard, reason } => format!("DeviceLost h={} r={}", heard, reason),
    }
}

fn ev_str(e: &AudioEvent) -> String {
    match e {
        AudioEvent::Underrun => "Underrun".to_string(),
        AudioEvent::DeviceChanged { sample_rate, channels } => format!("DeviceChanged({}/{})", sample_rate, channels),
        AudioEvent::Interrupted => "Interrupted".to_string(),
        AudioEvent::Resumed => "Resumed".to_string(),
        AudioEvent::Ended => "Ended".to_string(),
        AudioEvent::DeviceLost(m) => format!("DeviceLost({})", m),
    }
}

fn fx_str(fx: &Effects<Effect>) -> String {
    let mut parts: Vec<String> = Vec::new();
    for e in &fx.0 {
        parts.push(match e {
            Effect::WakeWorker => "W".to_string(),
            Effect::ClearBuffer => "C".to_string(),
            Effect::RewindTail(n) => format!("R{}", n),
            Effect::Emit(ev) => format!("E({})", ev_str(ev)),
        });
    }
    format!("[{}]", parts.join(","))
}

const NAMES: [&str; 17] = [
    "play", "pause", "flush", "finish", "pushed", "observe", "device_flushed", "pause_flushed",
    "wrote_while_paused", "wrote", "dry_poll", "device_underrun", "drain_poll", "interrupted",
    "resumed", "device_rebound", "device_lost",
];

const RATES: [u32; 3] = [44100, 48000, 96000];

fn main() {
    let rate: u32 = 48000;
    let mut rng = Rng(12345);
    let mut phase = Phase::default();
    let mut now: u64 = 1_000_000_000;
    for i in 0..1200u32 {
        if i > 0 && i % 100 == 0 {
            phase = Phase::default();
            println!("reset i={}", i);
        }
        let d = rng.below(30_000_000);
        let mut k = rng.below(17);
        if k == 16 && rng.below(20) != 0 {
            k = 4;
        }
        let frames = rng.below(3000);
        let fw = rng.below(500);
        let lat = rng.below(4000);
        let lat0 = if rng.below(4) == 0 { 0 } else { lat };
        let hb = rng.below(2) == 0;
        let sr = RATES[rng.below(3) as usize];
        let ch: u16 = if rng.below(2) == 0 { 2 } else { 1 };
        let fc = rng.below(3) == 0;
        let pm = rng.below(4) == 0;
        now += d;
        let t = Instant(now);
        let ev = match k {
            0 => Event::Play { now: t },
            1 => Event::Pause { now: t },
            2 => Event::Flush { now: t },
            3 => Event::Finish { now: t, has_buffered: hb },
            4 => Event::Pushed,
            5 => Event::Observe { now: t },
            6 => Event::DeviceFlushed,
            7 => Event::PauseFlushed { latency: lat },
            8 => Event::WroteWhilePaused { frames: fw },
            9 => Event::Wrote { frames, latency: lat, now: t },
            10 => Event::DryPoll { latency: lat0, now: t },
            11 => Event::DeviceUnderrun { now: t },
            12 => Event::DrainPoll { latency: lat0, now: t },
            13 => Event::Interrupted { now: t },
            14 => Event::Resumed { latency: lat, now: t },
            15 => Event::DeviceRebound { now: t, sample_rate: sr, channels: ch, format_changed: fc, pull_mode: pm },
            _ => Event::DeviceLost { reason: "unplugged".to_string(), now: t },
        };
        let fx = machine::step(&mut phase, rate, ev);
        println!(
            "i={} t={} ev={} | {} hA={} lA={} acc={} | {}",
            i,
            now,
            NAMES[k as usize],
            dump(&phase),
            phase.heard_at(t, rate),
            phase.latency_at(t, rate),
            phase.accepted_frames(),
            fx_str(&fx)
        );
    }
}
