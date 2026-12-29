// Path stroke dash golden (step 69.6): Rust printer for measure_contours and emit_dashed over
// generated paths. main.mojo prints the same text; the diff must be empty. Inputs come from a
// shared xorshift64 stream and exact dyadic coordinates, so both sides see identical bits.
use rune_svg::path_stroke::dash::{DashScratch, emit_dashed, measure_contours};
use rune_svg::path_stroke::{PathBuf, PathBuilder};

const N: usize = 1000;
const RES: [f32; 8] = [0.5, 1.0, 2.0, 0.0, -1.0, 0.00001, 100000.0, 3.7];
const BUDGETS: [usize; 3] = [3, 50, 100000];
const INTERVALS: [f32; 10] = [0.0, 0.5, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0, 8.0, 10.0];
const OFFSETS: [f32; 8] = [0.0, 0.25, 1.0, 2.0, 3.5, 5.0, -2.0, 100.0];
const MAXSEG: [usize; 3] = [3, 50, 100000];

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

fn h(x: f32) -> String {
    format!("{:08x}", x.to_bits())
}

fn p(q: rune_svg::geom::Point) -> String {
    format!("{},{}", h(q.x), h(q.y))
}

fn main() {
    let mut s: u64 = 0x9E3779B97F4A7C15;
    let mut scratch = DashScratch::default();
    for case in 0..N {
        let mut pb = PathBuilder::new();
        let x0 = coord(&mut s);
        let y0 = coord(&mut s);
        pb.move_to(x0, y0);
        let nsegs = 1 + (next(&mut s) % 5) as usize;
        for _ in 0..nsegs {
            match next(&mut s) % 4 {
                0 => {
                    let x = coord(&mut s);
                    let y = coord(&mut s);
                    pb.line_to(x, y);
                }
                1 => {
                    let x1 = coord(&mut s);
                    let y1 = coord(&mut s);
                    let x = coord(&mut s);
                    let y = coord(&mut s);
                    pb.quad_to(x1, y1, x, y);
                }
                2 => {
                    let x1 = coord(&mut s);
                    let y1 = coord(&mut s);
                    let x2 = coord(&mut s);
                    let y2 = coord(&mut s);
                    let x = coord(&mut s);
                    let y = coord(&mut s);
                    pb.cubic_to(x1, y1, x2, y2, x, y);
                }
                _ => {
                    pb.close();
                    let x = coord(&mut s);
                    let y = coord(&mut s);
                    pb.move_to(x, y);
                }
            }
        }
        let Some(path) = pb.finish() else {
            println!("case {case} nopath");
            continue;
        };
        let res = RES[(next(&mut s) % 8) as usize];
        let mut budget = BUDGETS[(next(&mut s) % 3) as usize];
        let total = measure_contours(&path, res, &mut budget, &mut scratch);
        let m = match total {
            Some(t) => format!("{:016x}", t.to_bits()),
            None => "none".to_string(),
        };
        println!("case {case} res {} budget {} measure {m} left {budget}", h(res), BUDGETS[0]);
        for e in 0..3 {
            let ilen = if next(&mut s) % 2 == 0 { 2 } else { 4 };
            let mut ints: Vec<f32> = Vec::new();
            for _ in 0..ilen {
                ints.push(INTERVALS[(next(&mut s) % 10) as usize]);
            }
            let off = OFFSETS[(next(&mut s) % 8) as usize];
            let maxs = MAXSEG[(next(&mut s) % 3) as usize];
            let mut out = PathBuf::new();
            let code = emit_dashed(&mut scratch, &ints, off, maxs, &mut out);
            let ints_s: Vec<String> = ints.iter().map(|&v| h(v)).collect();
            let verbs: Vec<String> = out.verbs.iter().map(|v| (*v as u8).to_string()).collect();
            let pts: Vec<String> = out.points.iter().map(|&q| p(q)).collect();
            let b = out.bounds();
            println!(
                "case {case} emit {e} ints {} off {} max {maxs} code {} verbs {} points {} bounds {} {} {} {}",
                ints_s.join(","),
                h(off),
                code as u8,
                verbs.join(","),
                pts.join(";"),
                h(b.left()),
                h(b.top()),
                h(b.right()),
                h(b.bottom()),
            );
        }
    }
}
