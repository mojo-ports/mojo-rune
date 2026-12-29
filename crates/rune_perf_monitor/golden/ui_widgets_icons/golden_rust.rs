// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/ui/widgets/icons.rs
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Golden printer: the same lines as golden.mojo. Compiles the upstream icons.rs unchanged against a
// `rune` shim crate (Color, LineCap, Shape, Op from rune-core and rune-shape).
#[path = "../../../../upstream/src/crates/rune-perf-monitor/src/ui/widgets/icons.rs"]
mod icons;

use icons::ChevronDir;
use rune::{Color, Op, Shape};

fn q(x: f32) -> i64 {
    (x as f64 * 1_000_000.0 + 0.5).floor() as i64
}

fn pts_str(points: &[[f32; 2]]) -> String {
    points
        .iter()
        .map(|p| format!("{},{}", q(p[0]), q(p[1])))
        .collect::<Vec<_>>()
        .join(" ")
}

fn dump(name: &str, s: &Shape) {
    println!("{} n={}", name, s.ops.len());
    for op in &s.ops {
        match op {
            Op::Stroke { points, closed, width, cap, color } => println!(
                "  S closed={} w={} cap={:?} c={} pts={}",
                closed, q(*width), cap, color.hex(), pts_str(points)
            ),
            Op::Fill { points, color, anti_alias } => {
                println!("  F aa={} c={} pts={}", anti_alias, color.hex(), pts_str(points))
            }
            _ => println!("  other"),
        }
    }
}

fn main() {
    let c = Color::WHITE;
    for size in [16.0f32, 24.0] {
        dump(&format!("chevron_up {}", size), &icons::chevron_shape(size, c, ChevronDir::Up));
        dump(&format!("chevron_down {}", size), &icons::chevron_shape(size, c, ChevronDir::Down));
        dump(&format!("chevron_left {}", size), &icons::chevron_shape(size, c, ChevronDir::Left));
        dump(&format!("chevron_right {}", size), &icons::chevron_shape(size, c, ChevronDir::Right));
        dump(
            &format!("chevron_pair {}", size),
            &icons::chevron_rtl_pair_shape(size, c, ChevronDir::Left, ChevronDir::Right),
        );
        dump(&format!("close {}", size), &icons::close_shape(size, c));
        dump(&format!("download {}", size), &icons::download_shape(size, c));
        dump(&format!("pause {}", size), &icons::pause_shape(size, c));
        dump(&format!("play {}", size), &icons::play_shape(size, c));
        dump(&format!("bolt {}", size), &icons::bolt_shape(size, c));
        dump(&format!("reset {}", size), &icons::reset_shape(size, c));
        dump(&format!("copy {}", size), &icons::copy_shape(size, c));
        dump(&format!("dock_right {}", size), &icons::dock_right_shape(size, c));
        dump(&format!("dock_bottom {}", size), &icons::dock_bottom_shape(size, c));
    }
}
