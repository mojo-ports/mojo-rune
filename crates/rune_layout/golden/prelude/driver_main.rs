// Rust golden printer for the scratch helpers (crates/rune_layout/scratch/helpers.mojo).
// Built against a copy of the upstream crate in which pub(crate) items are made pub (see build.sh);
// the upstream sources are never edited. Output format must match golden.mojo line for line.
use rune_layout::geom::{AbsoluteAxis, AvailableSpace, Point, Rect, Size};
use rune_layout::length::Dimension;
use rune_layout::scratch::*;
use rune_layout::types::{FlexDirection, FlexWrap, Overflow};

const VALS: [f32; 9] = [-3.5, -1.0, 0.0, 0.25, 1.0, 2.5, 7.0, 100.0, 0.5];

fn h(v: f32) -> String {
    format!("{:08x}", v.to_bits())
}

fn o(v: Option<f32>) -> String {
    match v {
        None => "-".to_string(),
        Some(x) => h(x),
    }
}

fn ax(a: AbsoluteAxis) -> &'static str {
    match a {
        AbsoluteAxis::Horizontal => "H",
        AbsoluteAxis::Vertical => "V",
    }
}

fn sz(s: Size<f32>) -> String {
    format!("{}:{}", h(s.width), h(s.height))
}

fn rc(r: Rect<f32>) -> String {
    format!("{}:{}:{}:{}", h(r.left), h(r.right), h(r.top), h(r.bottom))
}

fn av(a: AvailableSpace) -> String {
    match a {
        AvailableSpace::Definite(x) => format!("D{}", h(x)),
        AvailableSpace::MinContent => "MIN".to_string(),
        AvailableSpace::MaxContent => "MAX".to_string(),
    }
}

fn main() {
    let fds = [FlexDirection::Row, FlexDirection::Column, FlexDirection::RowReverse, FlexDirection::ColumnReverse];
    let wraps = [FlexWrap::NoWrap, FlexWrap::Wrap, FlexWrap::WrapReverse];
    let overflows = [Overflow::Visible, Overflow::Clip, Overflow::Hidden, Overflow::Scroll];

    // A: axis of direction, sum_axis_gaps
    for (fi, fd) in fds.iter().enumerate() {
        for n in 0..8usize {
            for g in 0..9usize {
                let gap = VALS[g];
                println!(
                    "A {} {} {} {} {} {}",
                    fi,
                    n,
                    g,
                    ax(dir_main_axis(*fd)),
                    ax(dir_cross_axis(*fd)),
                    h(sum_axis_gaps(gap, n))
                );
            }
        }
    }

    // B: wrap and overflow predicates
    for (wi, w) in wraps.iter().enumerate() {
        for (oi, ov) in overflows.iter().enumerate() {
            println!(
                "B {} {} {} {} {}",
                wi,
                oi,
                wrap_is_multi_line(*w) as u8,
                wrap_is_reverse(*w) as u8,
                o(overflow_auto_min(*ov))
            );
        }
    }

    // C: Size main/cross accessors and with_* setters
    for (fi, fd) in fds.iter().enumerate() {
        for wi in 0..9usize {
            for hi in 0..9usize {
                let s = Size { width: VALS[wi], height: VALS[hi] };
                let v = VALS[(wi + hi) % 9];
                println!(
                    "C {} {} {} {} {} {} {}",
                    fi,
                    wi,
                    hi,
                    h(s.main_axis(*fd)),
                    h(s.cross_axis(*fd)),
                    sz(s.with_main_axis(*fd, v)),
                    sz(s.with_cross_axis(*fd, v))
                );
            }
        }
    }

    // D: Rect edge accessors and axis sums
    for (fi, fd) in fds.iter().enumerate() {
        for a in 0..9usize {
            for b in 0..9usize {
                for c in 0..9usize {
                    let d = (a * 3 + b * 5 + c * 7) % 9;
                    let r = Rect { left: VALS[a], right: VALS[b], top: VALS[c], bottom: VALS[d] };
                    println!(
                        "D {} {} {} {} {} {} {} {} {}",
                        fi,
                        a,
                        b,
                        c,
                        d,
                        h(r.main_start(*fd)),
                        h(r.main_end(*fd)),
                        h(r.cross_start(*fd)),
                        h(r.cross_end(*fd))
                    );
                    println!("E {} {} {} {}", fi, rc(r), h(r.main_axis_sum(*fd)), h(r.cross_axis_sum(*fd)));
                }
            }
        }
    }

    // F: Point axis accessors
    for (fi, fd) in fds.iter().enumerate() {
        for x in 0..9usize {
            for y in 0..9usize {
                let p = Point { x: VALS[x], y: VALS[y] };
                println!("F {} {} {} {} {}", fi, x, y, h(p.main_axis(*fd)), h(p.cross_axis(*fd)));
            }
        }
    }

    // G: resolve_sizing_keyword over tag, value, stretch and basis (None or two values)
    let tag_names = ["len", "pct", "auto", "min", "max", "fitpx", "fitpct", "fit", "stretch"];
    for (ti, _) in tag_names.iter().enumerate() {
        for v in 0..9usize {
            let x = VALS[v];
            let style = match ti {
                0 => Dimension::length(x),
                1 => Dimension::percent(x),
                2 => Dimension::AUTO,
                3 => Dimension::MIN_CONTENT,
                4 => Dimension::MAX_CONTENT,
                5 => Dimension::fit_content_px(x),
                6 => Dimension::fit_content_percent(x),
                7 => Dimension::FIT_CONTENT,
                _ => Dimension::STRETCH,
            };
            for s in 0..3usize {
                for b in 0..3usize {
                    let stretch = match s {
                        0 => None,
                        1 => Some(x),
                        _ => Some(VALS[(v + 4) % 9]),
                    };
                    let basis = match b {
                        0 => None,
                        1 => Some(x),
                        _ => Some(VALS[(v + 2) % 9]),
                    };
                    let out = match resolve_sizing_keyword(style, stretch, basis) {
                        None => "-".to_string(),
                        Some(SizingKeywordResolution::Measure(a)) => format!("M{}", av(a)),
                        Some(SizingKeywordResolution::Exact(e)) => format!("X{}", h(e)),
                    };
                    println!("G {} {} {} {} {}", ti, v, s, b, out);
                }
            }
        }
    }
}
