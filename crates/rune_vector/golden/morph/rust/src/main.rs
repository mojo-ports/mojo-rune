// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector (verification driver)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Prints the same lines as golden/morph/morph_golden.mojo. Run from the repository root:
//   CARGO_TARGET_DIR=<scratch> cargo run --release --manifest-path crates/rune_vector/golden/morph/rust/Cargo.toml
//
// Includes upstream transform.rs, track.rs and morph.rs by path. morph.rs names its scratch
// submodule with `mod scratch;`, which resolves to src/scratch.rs (an include! wrapper). src/morph.rs
// is a symlink to the upstream file, so the nested module lookup finds src/scratch.rs.
#![allow(dead_code)]

#[path = "../../../../../../upstream/src/crates/rune-vector/src/transform.rs"]
mod transform;

#[path = "../../../../../../upstream/src/crates/rune-vector/src/track.rs"]
mod track;

#[path = "morph.rs"]
mod morph;

use morph::{
    circle_path, ellipse_path, morph_paths, regular_polygon_path,
    rounded_rect_path, star_path, trim_path, MorphPath,
};
use rune_shape::{Path, Subpath};
use track::{Track, TrackActivity, TrackEasing};

fn sub(points: Vec<[f32; 2]>, closed: bool) -> Subpath {
    Subpath { points, closed }
}

fn path(subs: Vec<Subpath>) -> Path {
    Path { subpaths: subs }
}

fn wave(n: usize, phase: i32) -> Vec<[f32; 2]> {
    (0..n)
        .map(|i| {
            let x = (i as i32 * 3 - 7 + phase) as f32;
            let y = (((i as i32 * i as i32 + phase) % 5 + 5) % 5) as f32 * 1.5;
            [x, y]
        })
        .collect()
}

fn dump(label: &str, p: &Path) {
    println!("{} subs {}", label, p.subpaths.len());
    for (si, s) in p.subpaths.iter().enumerate() {
        println!("s {} closed {} n {}", si, s.closed as u8, s.points.len());
        for q in &s.points {
            println!("p {:08x} {:08x}", q[0].to_bits(), q[1].to_bits());
        }
    }
}

fn main() {
    // Section 1: generators.
    dump("gen_ellipse", &ellipse_path([10.0, -4.0], [12.5, 7.25]));
    dump("gen_circle", &circle_path([1.0, 2.0], 9.0));
    dump("gen_rrect", &rounded_rect_path([-3.0, -2.0, 20.0, 14.0], [2.0, 3.0, 4.0, 1.0]));
    dump("gen_poly", &regular_polygon_path([0.0, 0.0], 8.0, 6, 0.5));
    dump("gen_star", &star_path([0.0, 0.0], 10.0, 4.0, 5, f32::NAN));

    // Section 2: morph_paths over pairs and times.
    let pairs: Vec<(&str, Path, Path)> = vec![
        ("circle_star", circle_path([0.0, 0.0], 10.0), star_path([0.0, 0.0], 10.0, 4.0, 5, f32::NAN)),
        ("rrect_poly", rounded_rect_path([0.0, 0.0, 16.0, 10.0], [3.0, 3.0, 3.0, 3.0]), regular_polygon_path([8.0, 5.0], 9.0, 7, 0.0)),
        (
            "open_closed",
            path(vec![sub(wave(9, 0), false)]),
            path(vec![sub(wave(6, 2), true), sub(wave(3, 1), false)]),
        ),
        ("wave_wave", path(vec![sub(wave(8, 0), true)]), path(vec![sub(wave(8, 3), true)])),
    ];
    for (name, a, b) in &pairs {
        for t in [0.0f32, 0.25, 0.5, 0.75, 1.0] {
            dump(&format!("morph {} t {}", name, t), &morph_paths(a, b, t));
        }
    }

    // Section 3 (best_cyclic_shift) is private upstream; it is covered through morph_paths above.

    // Section 4: trim_path, including wrap-around offsets.
    let base = path(vec![sub(wave(7, 1), true)]);
    for (s, e, o) in [(0.0f32, 1.0f32, 0.0f32), (0.2, 0.7, 0.0), (0.6, 0.1, 0.0), (0.3, 0.9, 0.4), (0.0, 0.5, -0.25)] {
        dump(&format!("trim {} {} {}", s, e, o), &trim_path(&base, s, e, o));
    }

    // Section 5: MorphPath sampling (Linear easing, 1.5 s).
    let mp = MorphPath::between(
        circle_path([0.0, 0.0], 6.0),
        star_path([0.0, 0.0], 9.0, 3.0, 4, f32::NAN),
        1.5,
        TrackEasing::Linear,
    );
    println!("mp duration {:08x}", mp.duration().to_bits());
    for t in [-0.5f64, 0.0, 0.3, 0.6, 1.0, 1.5, 2.0] {
        dump(&format!("mp sample {}", t), &mp.sample(t));
    }

    // Section 5: Track<f32> activity (port of Track::activity_at; Path tracks are deferred).
    let tracks: Vec<(&str, Track<f32>)> = vec![
        ("hold", Track::at(0.0, 1.0).hold(1.0, 2.0).linear(2.0, 3.0)),
        ("flat", Track::at(0.0, 1.0).linear(1.0, 1.0).linear(2.0, 1.0).linear(3.0, 4.0)),
        ("tail", Track::at(0.0, 0.0).linear(1.0, 1.0).linear(2.0, 1.0)),
        ("steps", Track::at(0.0, 0.0).hold(1.0, 1.0).hold(2.0, 0.0).hold(3.0, 0.0).linear(4.0, 2.0)),
        ("const", Track::constant(1.0)),
    ];
    let times = [-1.0f64, 0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5, 4.0, 5.0];
    for (name, tr) in &tracks {
        for fwd in [true, false] {
            for t in times {
                let a = tr.activity_at(t, fwd);
                let text = match a {
                    TrackActivity::Static => "static".to_string(),
                    TrackActivity::HoldUntil(w) => format!("hold {:016x}", w.to_bits()),
                    TrackActivity::Changing => "changing".to_string(),
                };
                println!("act {} {} {:?} {}", name, fwd as u8, t, text);
            }
        }
    }
}
