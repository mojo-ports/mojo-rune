// Golden printer for rune_el shared_types_86_5 (upstream rune-el).
// Includes window/system_chrome.rs and window/wide_color.rs unchanged. The other items come from
// files that depend on the rest of the crate (runtime/layout_read.rs, runtime/rect.rs,
// runtime/node_pack.rs, runtime/text_selection.rs), so their bodies are copied verbatim below
// and marked with the upstream line numbers.
// Prints the same lines as shared_types_86_5_golden.mojo; floats are printed as hex bits.
#![allow(dead_code, unused, unexpected_cfgs)]

#[path = "../../../../upstream/src/crates/rune-el/src/window/system_chrome.rs"]
mod system_chrome;
#[path = "../../../../upstream/src/crates/rune-el/src/window/wide_color.rs"]
mod wide_color;

use system_chrome::{ScreenEdges, StatusBarStyle, SystemChrome};
use wide_color::{WideColorBlend, WideColorDepth};

// ---- verbatim from runtime/layout_read.rs (WINDOW, ANCHOR, SCOPE, SCOPE_SEP, LITERAL, window_key,
// anchor_key, scoped_key, encode_user_key, decode_user_key, size, moved) ----
const WINDOW: &str = "\u{1}window:";
const ANCHOR: &str = "\u{1}anchor:";
const SCOPE: &str = "\u{1}scope:";
const SCOPE_SEP: char = '\u{2}';
const LITERAL: &str = "\u{1}literal:";
const MOVED: f32 = 0.5;

fn window_key(key: &str) -> String {
    format!("{WINDOW}{key}")
}

fn anchor_key(key: &str) -> String {
    format!("{ANCHOR}{key}")
}

fn scoped_key(scope: &str, key: &str) -> String {
    format!("{SCOPE}{scope}{SCOPE_SEP}{key}")
}

const FIELD_SELECTION_BOUNDS: &str = "\u{1}field_selection_bounds:";

fn encode_user_key(key: &str) -> String {
    if key.starts_with(LITERAL) || key.starts_with(FIELD_SELECTION_BOUNDS) {
        [LITERAL, key].concat()
    } else {
        key.to_owned()
    }
}

fn decode_user_key(key: &str) -> &str {
    key.strip_prefix(LITERAL).unwrap_or(key)
}

fn size(rect: [f32; 4]) -> [f32; 2] {
    [rect[2], rect[3]]
}

fn moved(a: Option<[f32; 4]>, b: Option<[f32; 4]>) -> bool {
    match (a, b) {
        (Some(a), Some(b)) => a.iter().zip(b).any(|(x, y)| (x - y).abs() > MOVED),
        (None, None) => false,
        _ => true,
    }
}

// ---- verbatim from runtime/rect.rs (intersect) ----
fn intersect(a: [f32; 4], b: [f32; 4]) -> [f32; 4] {
    [a[0].max(b[0]), a[1].max(b[1]), a[2].min(b[2]), a[3].min(b[3])]
}

// ---- verbatim from window/resize.rs (ResizeEdge, without cursor()) ----
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
enum ResizeEdge {
    North,
    South,
    East,
    West,
    NorthEast,
    NorthWest,
    SouthEast,
    SouthWest,
}

// ---- verbatim from runtime/node_pack.rs observable behaviour: NodeKey as Option<&str> ----
// (inline and shared storage are layout detail, see the Mojo module docstring)

// ---- verbatim from runtime/text_selection.rs (VirtualDocumentEndpoint, VirtualDocumentCopyRange) ----
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
struct VirtualDocumentEndpoint {
    row_index: usize,
    row_key: String,
    child_path: String,
    byte_offset: usize,
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
struct VirtualDocumentCopyRange {
    revision: u64,
    start: VirtualDocumentEndpoint,
    end: VirtualDocumentEndpoint,
    backward: bool,
    list_path: String,
}

impl VirtualDocumentCopyRange {
    fn anchor(&self) -> &VirtualDocumentEndpoint {
        if self.backward { &self.end } else { &self.start }
    }
    fn focus(&self) -> &VirtualDocumentEndpoint {
        if self.backward { &self.start } else { &self.end }
    }
}

struct Lcg(u64);

impl Lcg {
    fn next(&mut self) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0
    }
}

// Exact in f32: an integer below 2^20 divided by 64, minus 8192.
fn frand(r: &mut Lcg) -> f32 {
    ((r.next() % 1048576) as f32) / 64.0 - 8192.0
}

fn rect(r: &mut Lcg) -> [f32; 4] {
    [frand(r), frand(r), frand(r), frand(r)]
}

fn hx(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{:02x}", b)).collect()
}

fn hf(v: f32) -> String {
    format!("{:08x}", v.to_bits())
}

fn hrect(r: [f32; 4]) -> String {
    format!("{} {} {} {}", hf(r[0]), hf(r[1]), hf(r[2]), hf(r[3]))
}

const KEYS: [&str; 8] = ["", "a", "save", "\u{1}literal:x", "\u{1}window:q", "panel", "x\u{2}y", "\u{1}literal:"];
const NODE_KEYS: [Option<&str>; 6] = [
    Some(""),
    Some("row-1"),
    Some("row-1"),
    Some("a long key that exceeds fifteen bytes"),
    Some("b"),
    None,
];
const CHILDREN: [&str; 4] = ["", "t", "t/u", "cell"];

fn style_code(s: StatusBarStyle) -> u8 {
    match s {
        StatusBarStyle::Auto => 0,
        StatusBarStyle::Light => 1,
        StatusBarStyle::Dark => 2,
    }
}

fn edge_name(e: ResizeEdge) -> &'static str {
    match e {
        ResizeEdge::North => "North",
        ResizeEdge::South => "South",
        ResizeEdge::East => "East",
        ResizeEdge::West => "West",
        ResizeEdge::NorthEast => "NorthEast",
        ResizeEdge::NorthWest => "NorthWest",
        ResizeEdge::SouthEast => "SouthEast",
        ResizeEdge::SouthWest => "SouthWest",
    }
}

fn main() {
    const N: usize = 1200;

    // Enums and defaults.
    println!("wide blend={:?} {:?}", WideColorBlend::default(), WideColorBlend::Srgb);
    println!("wide depth={:?} {:?}", WideColorDepth::default(), WideColorDepth::Compact);
    for e in [
        ResizeEdge::North,
        ResizeEdge::South,
        ResizeEdge::East,
        ResizeEdge::West,
        ResizeEdge::NorthEast,
        ResizeEdge::NorthWest,
        ResizeEdge::SouthEast,
        ResizeEdge::SouthWest,
    ] {
        println!("edge {}", edge_name(e));
    }

    // SystemChrome: packed round trip, and diff of two chromes.
    let mut r = Lcg(1);
    for _ in 0..N {
        let raw = (r.next() % 65536) as u16;
        let c = SystemChrome::from_packed_u16(raw);
        let o = c.orientations.map(|o| o.bits() as i32).unwrap_or(-1);
        println!(
            "chrome {:04x} o={} h={} s={} home={} e={} re={:04x}",
            raw,
            o,
            c.status_bar_hidden as u8,
            style_code(c.status_bar_style),
            c.home_indicator_auto_hidden as u8,
            c.deferred_system_gesture_edges.bits(),
            c.to_packed_u16()
        );
        let raw2 = (r.next() % 65536) as u16;
        let c2 = SystemChrome::from_packed_u16(raw2);
        let d = c.diff(c2);
        println!(
            "diff {:04x} {:04x} {}{}{}{}",
            raw, raw2, d.orientations as u8, d.status_bar as u8, d.home_indicator as u8, d.deferred_edges as u8
        );
    }

    // intersect over random boxes.
    let mut r = Lcg(2);
    for _ in 0..N {
        let a = rect(&mut r);
        let b = rect(&mut r);
        println!("isect {}", hrect(intersect(a, b)));
    }

    // Key helpers over a pool of keys.
    let mut r = Lcg(3);
    for _ in 0..N {
        let k = KEYS[(r.next() % 8) as usize];
        let s = KEYS[(r.next() % 8) as usize];
        println!(
            "keys {} {} {} {} {}",
            hx(window_key(k).as_bytes()),
            hx(anchor_key(k).as_bytes()),
            hx(scoped_key(s, k).as_bytes()),
            hx(encode_user_key(k).as_bytes()),
            hx(decode_user_key(k).as_bytes())
        );
    }

    // size and moved over random rects, with some absent.
    let mut r = Lcg(4);
    for _ in 0..N {
        let a = rect(&mut r);
        let a_opt = if r.next() % 4 == 0 { None } else { Some(a) };
        let b = rect(&mut r);
        let b_opt = if r.next() % 4 == 0 { None } else { Some(b) };
        let sz = size(a);
        let mv = moved(a_opt, b_opt) as u8;
        println!("moved {} {} {} size {} {}", a_opt.is_some() as u8, b_opt.is_some() as u8, mv, hf(sz[0]), hf(sz[1]));
    }

    // NodeKey as Option<&str>: observable value and equality of two keys.
    let mut r = Lcg(5);
    for _ in 0..N {
        let a = NODE_KEYS[(r.next() % 6) as usize];
        let b = NODE_KEYS[(r.next() % 6) as usize];
        let shown = match a {
            Some(s) => hx(s.as_bytes()),
            None => "none".to_string(),
        };
        println!("nk {} {} eq={}", shown, a.is_none() as u8, (a == b) as u8);
    }

    // Virtual document endpoints and copy ranges.
    let mut r = Lcg(6);
    for _ in 0..N {
        let start = VirtualDocumentEndpoint {
            row_index: (r.next() % 50) as usize,
            row_key: KEYS[(r.next() % 8) as usize].to_string(),
            child_path: CHILDREN[(r.next() % 4) as usize].to_string(),
            byte_offset: (r.next() % 100) as usize,
        };
        let end = VirtualDocumentEndpoint {
            row_index: (r.next() % 50) as usize,
            row_key: KEYS[(r.next() % 8) as usize].to_string(),
            child_path: CHILDREN[(r.next() % 4) as usize].to_string(),
            byte_offset: (r.next() % 100) as usize,
        };
        let backward = r.next() % 2 == 1;
        let range = VirtualDocumentCopyRange {
            revision: 7,
            start,
            end,
            backward,
            list_path: CHILDREN[(r.next() % 4) as usize].to_string(),
        };
        let anchor = range.anchor();
        let focus = range.focus();
        println!(
            "range {} {} {} {} {} {} {}",
            backward as u8,
            anchor.row_index,
            anchor.byte_offset,
            focus.row_index,
            focus.byte_offset,
            hx(range.list_path.as_bytes()),
            hx(anchor.row_key.as_bytes())
        );
    }

    // encode_user_key with field-selection-bounds keys, seen_rect and seen_placement
    // (field_path_matches is exercised here with exact paths only).
    let fsb = [FIELD_SELECTION_BOUNDS, "composer"].concat();
    println!("fsb {} {}", hx(encode_user_key(&fsb).as_bytes()), hx(encode_user_key("plain").as_bytes()));
    let mut rects: std::collections::HashMap<String, Option<[f32; 4]>> = std::collections::HashMap::new();
    rects.insert("save".to_owned(), Some([1.0, 2.0, 3.0, 4.0]));
    rects.insert("gone".to_owned(), None);
    rects.insert(fsb.clone(), Some([5.0, 6.0, 7.0, 8.0]));
    let seen = |key: &str| -> Option<[f32; 4]> {
        if let Some(field) = key.strip_prefix(FIELD_SELECTION_BOUNDS) {
            let (path, b) = rects.iter().find_map(|(k, v)| {
                let p = k.strip_prefix(FIELD_SELECTION_BOUNDS)?;
                Some((p, (*v)?))
            })?;
            return (!field.is_empty() && path == field).then_some(b);
        }
        rects.get(key).copied().flatten()
    };
    for k in ["save", "gone", "missing", fsb.as_str(), "\u{1}field_selection_bounds:other"] {
        match seen(k) {
            Some(b) => println!("seen {} {}", hx(k.as_bytes()), hrect(b)),
            None => println!("seen {} none", hx(k.as_bytes())),
        }
    }
    let mut placements: std::collections::HashMap<String, Option<(u8, u8)>> = std::collections::HashMap::new();
    placements.insert("a".to_owned(), Some((1, 2)));
    placements.insert("b".to_owned(), None);
    for k in ["a", "b", "c"] {
        match placements.get(k).copied().flatten() {
            Some((s, a)) => println!("placement {k} {s} {a}"),
            None => println!("placement {k} none"),
        }
    }
}
