// Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/lib.rs (re-exports)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Golden printer: the same lines as golden.mojo, calling the leaf crates directly.
use rune_core::color::{hex, oklch, Color};
use rune_motion::{fling_commits, rubber_band, rubber_band_clamp, rubber_band_with, FlingRule, Spring, Transition, VelocityTracker};
use rune_shape::{LineCap, Shape};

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
    let mut vt: VelocityTracker<f32> = VelocityTracker::new();
    vt.add(0.0, 0.0);
    vt.add(0.1, 10.0);
    vt.add(0.2, 30.0);
    println!("velocity_tracker = {}", q(vt.velocity()));
    let tr = Transition::opacity();
    println!(
        "transition insertion_opacity = {} removal_opacity = {} pop_layout = {}",
        q(tr.insertion.opacity),
        q(tr.removal.opacity),
        tr.pop_layout
    );
    let sh = Shape::new()
        .rect([0.0, 0.0, 10.0, 5.0], Color::srgb(0x3b63fb))
        .line([0.0, 0.0], [10.0, 0.0], 2.0, LineCap::Butt, Color::BLACK);
    println!("shape ops = {}", sh.ops.len());
    println!("line_cap = {:?}", LineCap::Square);
}
