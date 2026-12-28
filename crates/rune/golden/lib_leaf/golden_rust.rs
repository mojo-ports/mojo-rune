// Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/lib.rs (re-exports)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Golden printer: the same lines as golden.mojo, calling the leaf crates directly.
use rune_core::color::{hex, oklch};
use rune_motion::{fling_commits, rubber_band, rubber_band_clamp, rubber_band_with, FlingRule, Spring};

fn q(x: f32) -> i64 {
    (x as f64 * 1_000_000.0 + 0.5).floor() as i64
}

fn main() {
    for s in ["#000000", "#3b63fb", "#ff880080", "zz"] {
        match hex(s) {
            Some(c) => println!("hex {} = {}", s, c.hex()),
            None => println!("hex {} = none", s),
        }
    }
    println!("oklch = {}", oklch(0.7, 0.1, 250.0).hex());
    for (o, d) in [(0.0f32, 300.0f32), (40.0, 300.0), (-80.0, 200.0)] {
        println!("rubber_band {} {} = {}", o, d, q(rubber_band(o, d)));
        println!("rubber_band_with {} {} = {}", o, d, q(rubber_band_with(o, d, 0.55)));
        println!("rubber_band_clamp {} {} = {}", o, d, q(rubber_band_clamp(o, 0.0, 100.0, d)));
    }
    let rule = FlingRule::default();
    for (t, v) in [(10.0f32, 600.0f32), (200.0, 0.0), (-30.0, -800.0)] {
        println!("fling_commits {} {} = {}", t, v, fling_commits(t, v, 300.0, rule));
    }
    let s = Spring { duration: 0.5, bounce: 0.2 };
    println!("spring omega = {}", q(s.omega()));
    println!("spring zeta = {}", q(s.zeta()));
}
