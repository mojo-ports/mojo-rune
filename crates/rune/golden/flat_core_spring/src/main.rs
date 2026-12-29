// Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/flat_core/spring.rs
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Golden printer: the same lines as golden.mojo. It includes the upstream spring.rs unchanged.
#![allow(dead_code)]

#[path = "../../../../../upstream/src/crates/rune/src/flat_core/spring.rs"]
mod spring;

use spring::{Prop, SpringParams, SpringTable};

fn fb(x: f32) -> String {
    format!("{:08x}", x.to_bits())
}

fn ob(o: Option<f32>) -> String {
    match o {
        Some(x) => fb(x),
        None => "none".to_string(),
    }
}

fn bit(b: bool) -> u8 {
    b as u8
}

fn main() {
    let p = SpringParams { duration: 0.3, bounce: 0.15 };
    let mut s = SpringTable::default();
    s.begin_frame();
    s.set_target(1, Prop::X, 42.0, p);
    s.gc();
    println!("mount get {}", ob(s.get(1, Prop::X)));
    println!("mount advance {}", bit(s.advance(1.0 / 60.0)));
    s.begin_frame();
    s.gc();
    println!("unmount get {}", ob(s.get(1, Prop::X)));

    let regimes = [
        (0.0f32, Prop::X, 100.0f32, false),
        (0.35, Prop::X, 100.0, true),
        (-0.5, Prop::X, 100.0, false),
        (0.0, Prop::FillA, 1.0, false),
    ];
    for (i, (bounce, prop, goal, _over)) in regimes.iter().copied().enumerate() {
        let sp = SpringParams { duration: 0.3, bounce };
        let mut st = SpringTable::default();
        for v in [0.0f32, goal] {
            st.begin_frame();
            st.set_target(7, prop, v, sp);
        }
        let mut peak = 0.0f32;
        let mut steps = 0u32;
        while st.advance(1.0 / 60.0) {
            peak = peak.max(st.get(7, prop).unwrap());
            steps += 1;
        }
        println!("regime {} steps {} peak {} final {}", i, steps, fb(peak), ob(st.get(7, prop)));
    }

    // Trajectory samples for critically damped, underdamped and overdamped springs.
    for (i, bounce) in [0.0f32, 0.2, -0.5].iter().copied().enumerate() {
        let sp = SpringParams { duration: 0.4, bounce };
        let mut st = SpringTable::default();
        for v in [0.0f32, 80.0] {
            st.begin_frame();
            st.set_target(3, Prop::Y, v, sp);
        }
        for f in 0..30 {
            let moving = st.advance(1.0 / 30.0);
            println!("traj {} frame {} {} {}", i, f, ob(st.get(3, Prop::Y)), bit(moving));
        }
    }

    // Retarget mid-flight: position stays continuous, then the new target is reached.
    let mut r = SpringTable::default();
    for v in [0.0f32, 100.0] {
        r.begin_frame();
        r.set_target(9, Prop::X, v, p);
    }
    println!("retarget advance {}", bit(r.advance(0.05)));
    println!("retarget before {}", ob(r.get(9, Prop::X)));
    r.begin_frame();
    r.set_target(9, Prop::X, 20.0, p);
    println!("retarget after {}", ob(r.get(9, Prop::X)));
    println!("retarget settle {} {}", bit(r.advance(5.0)), ob(r.get(9, Prop::X)));

    // Extreme valid parameters.
    let mut fast = SpringTable::default();
    let fp = SpringParams { duration: 1e-6, bounce: 0.0 };
    for v in [0.0f32, 100.0] {
        fast.begin_frame();
        fast.set_target(1, Prop::X, v, fp);
    }
    println!("fast advance {} {}", bit(fast.advance(1e-7)), ob(fast.get(1, Prop::X)));
    println!("fast settle {} {}", bit(fast.advance(1.0 / 60.0)), ob(fast.get(1, Prop::X)));

    for bounce in [-0.999f32, -0.9999] {
        let mut st = SpringTable::default();
        let sp = SpringParams { duration: 0.3, bounce };
        for v in [0.0f32, 100.0] {
            st.begin_frame();
            st.set_target(1, Prop::X, v, sp);
        }
        println!("overdamped {} advance {} {}", bounce, bit(st.advance(1.0)), ob(st.get(1, Prop::X)));
    }

    // Out-of-range duration or bounce snaps immediately.
    let bad = [
        SpringParams { duration: 1e-7, bounce: 0.0 },
        SpringParams { duration: 1e4, bounce: 0.0 },
        SpringParams { duration: 0.3, bounce: -1.0 },
        SpringParams { duration: 0.3, bounce: 1.0 },
    ];
    for (i, b) in bad.iter().copied().enumerate() {
        let mut st = SpringTable::default();
        st.begin_frame();
        st.set_target(1, Prop::X, 0.0, b);
        st.begin_frame();
        st.set_target(1, Prop::X, 50.0, b);
        println!("bad {} get {} advance {}", i, ob(st.get(1, Prop::X)), bit(st.advance(0.01)));
    }

    // Non-finite targets are ignored.
    let mut nf = SpringTable::default();
    nf.begin_frame();
    nf.set_target(1, Prop::W, f32::NAN, p);
    println!("nonfinite get {}", ob(nf.get(1, Prop::W)));
}
