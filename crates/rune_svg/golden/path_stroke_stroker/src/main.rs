// Path stroke stroker golden (step 69.7): Rust printer for PathStroker::stroke_into over generated
// paths. main.mojo prints the same text; the diff must be empty. Inputs come from a shared xorshift64
// stream and dyadic coordinates, so both sides see identical bits.
use rune_svg::geom::{Cap, Join, Point};
use rune_svg::path_stroke::{PathBuf, PathBuilder, PathStroker, Segment, Stroke};

const N: usize = 1000;
const WIDTHS: [f32; 6] = [2.0, 1.0, 0.0, -1.0, 8.0, 0.5];
const RES: [f32; 6] = [1.0, 0.5, 2.0, 0.0, -1.0, 4.0];
const MITERS: [f32; 4] = [4.0, 1.0, 0.5, 10.0];
const CAPS: [Cap; 3] = [Cap::Butt, Cap::Square, Cap::Round];
const JOINS: [Join; 3] = [Join::Bevel, Join::Miter, Join::Round];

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

fn p(q: Point) -> String {
    format!("{},{}", h(q.x), h(q.y))
}

fn main() {
    let mut s: u64 = 0x9E3779B97F4A7C15;
    let mut stroker = PathStroker::new();
    for case in 0..N {
        let mut pb = PathBuilder::new();
        let x0 = coord(&mut s);
        let y0 = coord(&mut s);
        pb.move_to(x0, y0);
        let nsegs = 1 + (next(&mut s) % 5) as usize;
        for _ in 0..nsegs {
            match next(&mut s) % 5 {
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
                3 => {
                    let x1 = coord(&mut s);
                    let y1 = coord(&mut s);
                    let x = coord(&mut s);
                    let y = coord(&mut s);
                    let w = ((next(&mut s) % 16) + 1) as f32 / 8.0;
                    pb.conic_to(x1, y1, x, y, w);
                }
                _ => pb.close(),
            }
        }
        let path: PathBuf = match pb.finish() {
            Some(path) => path,
            None => {
                println!("case {case} empty");
                continue;
            }
        };
        let width = WIDTHS[(next(&mut s) % 6) as usize];
        let res = RES[(next(&mut s) % 6) as usize];
        let miter_limit = MITERS[(next(&mut s) % 4) as usize];
        let cap = CAPS[(next(&mut s) % 3) as usize];
        let join = JOINS[(next(&mut s) % 3) as usize];
        let style = Stroke {
            width,
            miter_limit,
            cap,
            join,
        };
        let mut out = PathBuf::default();
        let ok = stroker.stroke_into(&path, &style, res, &mut out);
        let mut line = format!("case {case} {}", if ok { "ok" } else { "fail" });
        for seg in out.segments() {
            let part = match seg {
                Segment::MoveTo(a) => format!(" M {}", p(a)),
                Segment::LineTo(a) => format!(" L {}", p(a)),
                Segment::QuadTo(a, b) => format!(" Q {} {}", p(a), p(b)),
                Segment::CubicTo(a, b, c) => format!(" C {} {} {}", p(a), p(b), p(c)),
                Segment::ConicTo(a, b, w) => format!(" K {} {} {}", p(a), p(b), h(w)),
                Segment::Close => " Z".to_string(),
            };
            line.push_str(&part);
        }
        println!("{line}");
    }
}
