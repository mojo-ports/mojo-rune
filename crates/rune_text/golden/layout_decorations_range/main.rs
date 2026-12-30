// Rust reference printer for the pure layout helpers covered by Step 47.2.
// The arithmetic mirrors upstream layout/indent.rs and layout/justify.rs;
// cluster snapping mirrors layout/decorations/range.rs over explicit cluster ranges.

#[derive(Clone, Copy)]
struct LineLayout {
    first: f32,
    wrap: f32,
    nowrap: bool,
}

fn indent_px(text_indent: f32, scale: f32) -> f32 {
    if text_indent == 0.0 || !text_indent.is_finite() {
        0.0
    } else {
        (text_indent * scale).clamp(-1e7, 1e7).round()
    }
}

fn resolve_line_box(
    layouts: &[LineLayout],
    para: usize,
    line: usize,
    block_indent: f32,
    right_pad: f32,
    extra_hang: f32,
    rtl: bool,
    scale: f32,
    max_width: Option<f32>,
    layout_max: f32,
) -> (f32, f32, bool) {
    let ll = layouts.get(para).copied().unwrap_or(LineLayout { first: 0.0, wrap: 0.0, nowrap: false });
    let ll_px = indent_px(if line == 0 { ll.first } else { ll.wrap }, scale);
    let total = extra_hang + ll_px;
    let x = block_indent + if rtl { 0.0 } else { total };
    let max = if total != 0.0 || ll.nowrap {
        max_width.map_or(f32::MAX, |w| (w - block_indent - right_pad - total).max(0.0))
    } else {
        max_width.map_or(f32::MAX, |w| (w - block_indent - right_pad).max(1.0)).min(layout_max)
    };
    (x, max, ll.nowrap)
}

fn snap(clusters: &[(usize, usize)], a: usize, b: usize) -> (usize, usize) {
    if a >= b { return (a, b); }
    let mut start = a;
    let mut end = b;
    if let Some(&(s, _)) = clusters.iter().find(|&&(s, e)| s <= a && a < e) { start = start.min(s); }
    if let Some(&(_, e)) = clusters.iter().find(|&&(s, e)| s <= b - 1 && b - 1 < e) { end = end.max(e); }
    (start, end)
}

fn is_rtl(c: char) -> bool {
    matches!(c as u32,
        0x0590..=0x08ff | 0xfb1d..=0xfdff | 0xfe70..=0xfeff |
        0x10800..=0x10fff | 0x1e800..=0x1efff | 0x202b | 0x202e | 0x2067)
}

fn eligible(text: &str, mono: bool, rtl_base: bool, plain_blocks: bool) -> bool {
    !mono && !rtl_base && plain_blocks && !text.contains('\t') && !text.chars().any(is_rtl)
}

fn bits(v: f32) -> String { v.to_bits().to_string() }

fn main() {
    for v in [-2.0, -0.25, 0.0, 1.2, f32::NAN, f32::INFINITY] {
        println!("indent {}", bits(indent_px(v, 1.5)));
    }
    let layouts = [LineLayout { first: 3.0, wrap: -2.0, nowrap: false }, LineLayout { first: 0.0, wrap: 0.0, nowrap: true }];
    for (p, l, extra, rtl, width) in [(0, 0, 4.0, false, Some(100.0)), (0, 1, 0.0, false, Some(100.0)), (1, 0, 0.0, true, Some(100.0)), (3, 0, 0.0, false, None)] {
        let (x, max, nowrap) = resolve_line_box(&layouts, p, l, 10.0, 5.0, extra, rtl, 2.0, width, 80.0);
        println!("line {} {} {}", bits(x), bits(max), nowrap as u8);
    }
    let clusters = [(0, 2), (2, 3), (3, 7)];
    for (a, b) in [(1, 4), (2, 3), (4, 4)] {
        let (s, e) = snap(&clusters, a, b);
        println!("snap {s} {e}");
    }
    for (text, mono, rtl, blocks) in [("hello", false, false, true), ("a\tb", false, false, true), ("שלום", false, false, true), ("hello", true, false, true), ("hello", false, true, true), ("hello", false, false, false)] {
        println!("eligible {}", eligible(text, mono, rtl, blocks) as u8);
    }
}
