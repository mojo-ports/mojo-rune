// Aaa raster golden (step 69.10): Rust printer for aaa/raster.rs (Mask over generated paths,
// styles, formats, origins, sizes, dashes and transforms). main.mojo prints the same text;
// run.sh diffs them. Each line is the case index, the placement, the buffer length and an
// FNV-1a hash of the mask bytes. Inputs come from a shared xorshift64 stream and dyadic
// coordinates. Upstream geom.rs, path_stroke, aaa/flatten.rs, aaa/scan.rs and aaa/raster.rs are
// included by path because the aaa module is private in the crate.
#![allow(dead_code, unused_imports)]

extern crate alloc;

#[path = "../../../../../upstream/src/crates/rune-alloc/src/sort.rs"]
mod alloc_sort;
extern crate self as rune_core;
pub mod sort {
    pub use crate::alloc_sort::*;
}

#[path = "../../../../../upstream/src/crates/rune-svg/src/geom.rs"]
mod geom;
#[path = "../../../../../upstream/src/crates/rune-svg/src/path_stroke/mod.rs"]
mod path_stroke;
#[path = "../../../../../upstream/src/crates/rune-svg/src/aaa/flatten.rs"]
mod flatten;
#[path = "../../../../../upstream/src/crates/rune-svg/src/aaa/scan.rs"]
mod scan;
#[path = "../../../../../upstream/src/crates/rune-svg/src/aaa/raster.rs"]
mod raster;

use geom::{Cap, Command, Fill, Format, Join, Origin, Point, Transform};
use path_stroke::Stroke;
use raster::Mask;

/// The aaa fill scratch lives in aaa/mod.rs, which this golden does not include. The raster
/// path never reads it, so only the methods that Scratch calls are kept.
#[derive(Default, Debug)]
pub struct AaaFillScratch;

impl AaaFillScratch {
    fn clear(&mut self) {}
    fn heap_bytes(&self) -> usize {
        0
    }
}

const N: usize = 1000;

fn next(s: &mut u64) -> u64 {
    let mut x = *s;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *s = x;
    x
}

fn coord(s: &mut u64) -> f32 {
    ((next(s) % 2001) as f32 - 1000.0) / 8.0
}

fn main() {
    let mut s: u64 = 88172645463325252;
    for i in 0..N {
        let r_style = next(&mut s) % 4;
        let r_w = next(&mut s) % 24;
        let r_cap = next(&mut s) % 3;
        let r_join = next(&mut s) % 3;
        let r_dash = next(&mut s) % 3;
        let r_da = next(&mut s) % 8;
        let r_db = next(&mut s) % 8;
        let r_doff = next(&mut s) % 5;
        let r_fmt = next(&mut s) % 2;
        let r_origin = next(&mut s) % 2;
        let r_size = next(&mut s) % 3;
        let r_tf = next(&mut s) % 3;
        let r_ox = next(&mut s) % 9;
        let r_oy = next(&mut s) % 9;
        let nops = 2 + next(&mut s) % 7;
        let mut cmds: Vec<Command> = Vec::new();
        for _ in 0..nops {
            match next(&mut s) % 6 {
                0 => {
                    let x = coord(&mut s);
                    let y = coord(&mut s);
                    cmds.push(Command::MoveTo(Point::new(x, y)));
                }
                1 | 2 => {
                    let x = coord(&mut s);
                    let y = coord(&mut s);
                    cmds.push(Command::LineTo(Point::new(x, y)));
                }
                3 => {
                    let cx = coord(&mut s);
                    let cy = coord(&mut s);
                    let x = coord(&mut s);
                    let y = coord(&mut s);
                    cmds.push(Command::QuadTo(Point::new(cx, cy), Point::new(x, y)));
                }
                4 => {
                    let c1x = coord(&mut s);
                    let c1y = coord(&mut s);
                    let c2x = coord(&mut s);
                    let c2y = coord(&mut s);
                    let x = coord(&mut s);
                    let y = coord(&mut s);
                    cmds.push(Command::CurveTo(
                        Point::new(c1x, c1y),
                        Point::new(c2x, c2y),
                        Point::new(x, y),
                    ));
                }
                _ => cmds.push(Command::Close),
            }
        }

        let stroke_w = (r_w + 1) as f32 / 4.0;
        let mut stroke = Stroke::new(stroke_w);
        stroke.cap = match r_cap {
            0 => Cap::Butt,
            1 => Cap::Square,
            _ => Cap::Round,
        };
        stroke.join = match r_join {
            0 => Join::Bevel,
            1 => Join::Miter,
            _ => Join::Round,
        };
        let da = (r_da + 1) as f32 / 2.0;
        let db = (r_db + 1) as f32 / 4.0;
        let dashes: Vec<f32> = match r_dash {
            0 => vec![da, db],
            1 => vec![da, db, da],
            _ => vec![],
        };
        let dash_off = r_doff as f32 / 2.0;
        let tf = match r_tf {
            1 => Some(Transform::new(1.5, 0.0, 0.0, 0.75, 0.0, 0.0)),
            2 => Some(Transform::new(0.5, 0.0, 0.0, 0.5, 3.0, -2.0)),
            _ => None,
        };
        let off = Point::new((r_ox as f32 - 4.0) / 4.0, (r_oy as f32 - 4.0) / 4.0);

        let mut m = Mask::new(&cmds)
            .format(if r_fmt == 0 { Format::Alpha } else { Format::Subpixel })
            .origin(if r_origin == 0 { Origin::TopLeft } else { Origin::BottomLeft })
            .offset(off)
            .transform(tf);
        if r_size == 1 {
            m = m.size(40, 30);
        } else if r_size == 2 {
            m = m.size(17, 9);
        }
        m = match r_style {
            0 => m.style(Fill::NonZero),
            1 => m.style(Fill::EvenOdd),
            2 => m.style(stroke).dashes(&dashes, dash_off),
            _ => m.embolden(stroke_w),
        };
        let (out, p) = m.render();
        let mut h: u64 = 0xcbf29ce484222325;
        for b in &out {
            h ^= *b as u64;
            h = h.wrapping_mul(0x100000001b3);
        }
        println!(
            "case {} {} {} {} {} {} {}",
            i, p.left, p.top, p.width, p.height, out.len(), h
        );
    }
}
