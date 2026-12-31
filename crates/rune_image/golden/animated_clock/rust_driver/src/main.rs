// Driver for golden/animated_clock (part 79.1). Compiles upstream animated/clock.rs unchanged
// (it only uses std) and runs a fixed scripted trace of AnimClock operations. Every float is
// printed as its bit pattern so the comparison is exact. `at_ends` is copied verbatim from
// upstream animated/mod.rs, which cannot be compiled on its own.
#[path = "../../../../../../upstream/src/crates/rune-image/src/animated/clock.rs"]
#[allow(dead_code)]
mod clock;

use clock::{AnimClock, ClockSample, ClockStamp};

#[allow(dead_code)]
pub(crate) fn at_ends(ends: &[f64], plays: Option<u32>, t: f64) -> (usize, Option<f64>) {
    let last = ends.len() - 1;
    let period = ends[last];
    let play = (t.max(0.0) / period).floor();
    if plays.is_some_and(|n| play >= f64::from(n)) {
        return (last, None);
    }
    let within = t.max(0.0) - play * period;
    let i = ends.partition_point(|&end| end <= within).min(last);
    (i, Some(play * period + ends[i]))
}

struct Lcg(u64);
impl Lcg {
    fn next(&mut self, m: u64) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) & 0x7fff_ffff;
        self.0 % m
    }
}

fn opt_bits(v: Option<f64>) -> String {
    match v {
        Some(x) => x.to_bits().to_string(),
        None => "-".to_string(),
    }
}

fn sample_line(s: &ClockSample) -> String {
    format!("{} {} {}", s.eff.to_bits(), s.to_raw(s.eff + 0.5).to_bits(), s.paused as u8)
}

fn main() {
    let mut rng = Lcg(12345);
    let mut c = AnimClock::default();
    let mut now = 0.0f64;
    let mut stamps: Vec<ClockStamp> = Vec::new();
    let mut last_sample: Option<ClockSample> = None;
    for step in 0..400 {
        let op = rng.next(12);
        match op {
            0..=3 => {
                now += rng.next(1000) as f64 / 500.0;
                let s = c.sample(now);
                last_sample = Some(s);
                println!("{step} sample {} {} {}", sample_line(&s), c.is_paused() as u8, c.is_frozen() as u8);
            }
            4 => {
                let p = rng.next(2) == 0;
                let r = c.set_paused(p);
                println!("{step} pause {} {} {} {}", p as u8, r as u8, c.is_paused() as u8, c.is_frozen() as u8);
            }
            5 | 6 => {
                let st = c.stamp();
                stamps.push(st);
                println!("{step} stamp {}", stamps.len());
            }
            7 => {
                let running: Vec<u8> = stamps.iter().map(|s| s.is_running() as u8).collect();
                let joined: Vec<String> = running.iter().map(|b| b.to_string()).collect();
                println!("{step} running {}", joined.join(" "));
            }
            8 => {
                if let Some(s) = last_sample {
                    let d = s.eff + rng.next(500) as f64 / 1000.0;
                    println!("{step} to_raw {} {}", s.to_raw(d).to_bits(), d.to_bits());
                } else {
                    println!("{step} to_raw none");
                }
            }
            9 => {
                // Non-finite times are clamped to 0 by sample().
                let bad = if rng.next(2) == 0 { f64::NAN } else { f64::INFINITY };
                let s = c.sample(bad);
                last_sample = Some(s);
                println!("{step} sample_bad {}", sample_line(&s));
            }
            10 => {
                // A stamp outlives its clock: running only while the clock is alive.
                let st = {
                    let mut c2 = AnimClock::default();
                    let s = c2.stamp();
                    println!("{step} scoped_alive {}", s.is_running() as u8);
                    s
                };
                println!("{step} scoped_dropped {}", st.is_running() as u8);
            }
            _ => {
                let t = rng.next(4000) as f64 / 100.0;
                let ends = [0.5f64, 1.25, 2.0];
                let plays = if rng.next(2) == 0 { None } else { Some(2u32) };
                let (i, ch) = at_ends(&ends, plays, t);
                println!("{step} at_ends {} {}", i, opt_bits(ch));
            }
        }
    }
    println!("final {} {}", opt_bits(last_sample.map(|s| s.eff)), stamps.len());
}
