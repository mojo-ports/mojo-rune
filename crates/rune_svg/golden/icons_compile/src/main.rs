// Icons-compile golden (step 68.3): Rust printer for the icons.tsv rows next to this file
// (bundled themes/opencode icon bodies, made by make_icons.py).
// Uses the public compile_icon_plan and to_canvas_ops path (DrawCmd is crate-private upstream).
// The Mojo driver (main.mojo) prints the same text; diff must be empty.
// Floats are printed as IEEE bit patterns so the comparison is exact.
use std::fmt::Write as _;
use std::fs;

use rune_svg::{CanvasDrawOp, CanvasPaint, CanvasFill, CanvasStroke, compile_icon_plan};

fn hex64(v: f64) -> String {
    format!("{:016x}", v.to_bits())
}

fn hex32(v: f32) -> String {
    format!("{:08x}", v.to_bits())
}

fn paint_text(p: &CanvasPaint) -> String {
    match p {
        CanvasPaint::Color(c) => format!("color:{c}"),
        CanvasPaint::LinearGradient(g) => {
            let mut s = format!(
                "lin:{},{},{},{}",
                hex64(g.x0),
                hex64(g.y0),
                hex64(g.x1),
                hex64(g.y1)
            );
            s.push('[');
            for st in &g.stops {
                let _ = write!(s, "{}~{};", hex32(st.offset), st.color);
            }
            s.push(']');
            s
        }
        CanvasPaint::RadialGradient(g) => {
            let mut s = format!(
                "rad:{},{},{},{},{},{}",
                hex64(g.x0),
                hex64(g.y0),
                hex64(g.r0),
                hex64(g.x1),
                hex64(g.y1),
                hex64(g.r1)
            );
            s.push('[');
            for st in &g.stops {
                let _ = write!(s, "{}~{};", hex32(st.offset), st.color);
            }
            s.push(']');
            s
        }
    }
}

fn fill_line(f: &CanvasFill) -> String {
    format!("FILL {} {} {}", f.rule as u8, hex64(f.alpha), paint_text(&f.paint))
}

fn stroke_line(s: &CanvasStroke) -> String {
    let dash: Vec<String> = s.dash.iter().map(|d| hex64(*d)).collect();
    let dash = if dash.is_empty() { "-".to_string() } else { dash.join(",") };
    format!(
        "STROKE {} {} {} {} {} {} {} {}",
        hex64(s.width),
        s.cap as u8,
        s.join as u8,
        hex64(s.miter_limit),
        hex64(s.alpha),
        dash,
        hex64(s.dash_offset),
        paint_text(&s.paint)
    )
}

fn op_lines(out: &mut String, op: &CanvasDrawOp) {
    let ctm: Vec<String> = op.ctm.iter().map(|v| hex64(*v)).collect();
    let _ = writeln!(out, "OP {}", ctm.join(","));
    let _ = writeln!(out, "PATH {}", op.path);
    for c in &op.clips {
        let _ = writeln!(out, "CLIP {} {}", c.rule as u8, c.path);
    }
    if let Some(f) = &op.fill {
        let _ = writeln!(out, "{}", fill_line(f));
    }
    if let Some(s) = &op.stroke {
        let _ = writeln!(out, "{}", stroke_line(s));
        if let Some(ns) = &s.non_scaling_path {
            let _ = writeln!(out, "NSPATH {ns}");
        }
    }
}

fn main() {
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/icons.tsv");
    let text = fs::read_to_string(path).expect("read icons.tsv");
    let mut out = String::new();
    for line in text.lines() {
        let f: Vec<&str> = line.splitn(6, '\t').collect();
        assert_eq!(f.len(), 6, "bad row");
        let (name, view_hex, px, color, scale, body) = (f[0], f[1], f[2], f[3], f[4], f[5]);
        let v = f32::from_bits(u32::from_str_radix(view_hex, 16).expect("view"));
        let px: u32 = px.parse().expect("px");
        let c = u32::from_str_radix(color, 16).expect("color");
        let rgba = c.to_be_bytes();
        let scale_f = scale.parse::<u32>().expect("scale") as f32 / 1000.0;
        let _ = writeln!(out, "CASE {name}");
        match compile_icon_plan(body, [0.0, 0.0, v, v], px, rgba, scale_f) {
            Err(_) => {
                let _ = writeln!(out, "ERR");
            }
            Ok(plan) => match plan.to_canvas_ops() {
                None => {
                    let _ = writeln!(out, "NONE");
                }
                Some(canvas) => {
                    let _ = writeln!(out, "OK px={} ops={}", canvas.px, canvas.ops.len());
                    for op in &canvas.ops {
                        op_lines(&mut out, op);
                    }
                }
            },
        }
    }
    print!("{out}");
}
