// Rust oracle for the COLR port (color/). Usage: color_oracle <work-dir>
// Generates FONTS random sfnt fonts with COLR v1 paint graphs (all formats 1..32, variation
// deltas, clip boxes, v0 layers, cycles), writes f<N>.bin into <work-dir>, then prints the
// painter trace and glyph bounds of every (font, gid, coords) case. The Mojo driver reads the same
// fixtures and must print identical text. Floats are printed as their u32 bit patterns.
use std::fmt::Write as _;
use std::io::Write as _;

use rune_font::{
    Affine2D, Brush, ClipBox, ColorPainter, Colr, CompositeMode, FontRef, GlyphId,
};

const FONTS: usize = 60;
const GLYPHS: u16 = 10;
const DELTAS: usize = 5;

struct Rng(u64);
impl Rng {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        self.0 >> 33
    }
    fn below(&mut self, n: u64) -> u64 {
        self.next() % n
    }
    fn range(&mut self, lo: i64, hi: i64) -> i64 {
        lo + self.below((hi - lo + 1) as u64) as i64
    }
    fn chance(&mut self, pct: u64) -> bool {
        self.below(100) < pct
    }
}

fn pu16(o: &mut Vec<u8>, v: u16) {
    o.extend_from_slice(&v.to_be_bytes());
}
fn pi16(o: &mut Vec<u8>, v: i16) {
    o.extend_from_slice(&v.to_be_bytes());
}
fn pu24(o: &mut Vec<u8>, v: u32) {
    o.extend_from_slice(&[(v >> 16) as u8, (v >> 8) as u8, v as u8]);
}
fn pu32(o: &mut Vec<u8>, v: u32) {
    o.extend_from_slice(&v.to_be_bytes());
}
fn set32(o: &mut [u8], pos: usize, v: u32) {
    o[pos..pos + 4].copy_from_slice(&v.to_be_bytes());
}

fn rect_glyph(x0: i16, y0: i16, x1: i16, y1: i16) -> Vec<u8> {
    let mut g = Vec::new();
    for v in [1, x0, y0, x1, y1, 3, 0] {
        pi16(&mut g, v);
    }
    g.extend_from_slice(&[0x01; 4]);
    for v in [x0, x1 - x0, 0, x0 - x1, y0, 0, y1 - y0, y0 - y1] {
        pi16(&mut g, v);
    }
    g
}

fn build_sfnt(mut tables: Vec<(u32, Vec<u8>)>) -> Vec<u8> {
    tables.sort_by_key(|t| t.0);
    let mut out = Vec::new();
    pu32(&mut out, 0x0001_0000);
    pu16(&mut out, tables.len() as u16);
    out.extend_from_slice(&[0u8; 6]);
    let mut off = 12 + tables.len() * 16;
    for (tag, data) in &tables {
        out.extend_from_slice(&tag.to_be_bytes());
        pu32(&mut out, 0);
        pu32(&mut out, off as u32);
        pu32(&mut out, data.len() as u32);
        off += (data.len() + 3) & !3;
    }
    for (_, data) in &tables {
        out.extend_from_slice(data);
        while out.len() % 4 != 0 {
            out.push(0);
        }
    }
    out
}

fn base_tables(glyphs: &[Option<Vec<u8>>]) -> Vec<(u32, Vec<u8>)> {
    let n = glyphs.len() as u16;
    let mut head = vec![0u8; 54];
    head[18..20].copy_from_slice(&1000u16.to_be_bytes());
    head[50..52].copy_from_slice(&1i16.to_be_bytes());
    let mut hhea = vec![0u8; 36];
    hhea[34..36].copy_from_slice(&n.to_be_bytes());
    let mut maxp = Vec::new();
    pu32(&mut maxp, 0x0000_5000);
    pu16(&mut maxp, n);
    let mut hmtx = Vec::new();
    for entry in glyphs {
        let lsb = entry
            .as_ref()
            .filter(|b| b.len() >= 4)
            .map_or(0, |b| i16::from_be_bytes([b[2], b[3]]));
        pi16(&mut hmtx, 500);
        pi16(&mut hmtx, lsb);
    }
    let (mut loca, mut glyf) = (Vec::new(), Vec::new());
    for entry in glyphs {
        pu32(&mut loca, glyf.len() as u32);
        if let Some(bytes) = entry {
            glyf.extend_from_slice(bytes);
            if glyf.len() % 2 == 1 {
                glyf.push(0);
            }
        }
    }
    pu32(&mut loca, glyf.len() as u32);
    vec![
        (0x6865_6164, head),
        (0x6868_6561, hhea),
        (0x6D61_7870, maxp),
        (0x686D_7478, hmtx),
        (0x6C6F_6361, loca),
        (0x676C_7966, glyf),
    ]
}

// Fixed part size and variation-base position per paint format (Paint format table, OpenType 1.9).
fn fixed_size(fmt: u8) -> (usize, Option<usize>) {
    match fmt {
        1 => (6, None),
        2 => (5, None),
        3 => (9, Some(5)),
        4 | 6 => (16, None),
        5 | 7 => (20, Some(16)),
        8 => (12, None),
        9 => (16, Some(12)),
        10 => (6, None),
        11 => (3, None),
        12 => (7, None),
        13 => (7, None),
        14 => (8, None),
        15 => (12, Some(8)),
        16 => (8, None),
        17 => (12, Some(8)),
        18 => (12, None),
        19 => (16, Some(12)),
        20 => (6, None),
        21 => (10, Some(6)),
        22 => (10, None),
        23 => (14, Some(10)),
        24 => (6, None),
        25 => (10, Some(6)),
        26 => (10, None),
        27 => (14, Some(10)),
        28 => (8, None),
        29 => (12, Some(8)),
        30 => (12, None),
        31 => (16, Some(12)),
        _ => (8, None),
    }
}

struct Node {
    fmt: u8,
    children: Vec<usize>,
    var: bool,
    vb: u32,
    count: usize,
    total: usize,
    off: usize,
}

fn build_font(rng: &mut Rng) -> Vec<u8> {
    // Glyphs: every third is absent.
    let mut glyphs: Vec<Option<Vec<u8>>> = Vec::new();
    for g in 0..GLYPHS {
        if g % 3 == 0 {
            glyphs.push(None);
        } else {
            let x0 = rng.range(-50, 50) as i16;
            let y0 = rng.range(-50, 50) as i16;
            let x1 = x0 + rng.range(10, 200) as i16;
            let y1 = y0 + rng.range(10, 200) as i16;
            glyphs.push(Some(rect_glyph(x0, y0, x1, y1)));
        }
    }
    let k = 4 + rng.below(12) as usize;
    let mut nodes: Vec<Node> = Vec::new();
    for i in 0..k {
        let fmt = [1u8, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32]
            [rng.below(32) as usize];
        let (fixed, vpos) = fixed_size(fmt);
        let var = vpos.is_some() && rng.chance(70);
        let mut children = Vec::new();
        let nchild = match fmt {
            10 | 12 | 13 | 14 | 15 | 16..=31 => 1,
            32 => 2,
            _ => 0,
        };
        for _ in 0..nchild {
            let c = if rng.chance(12) { rng.below((i + 1) as u64) as usize } else { (i + 1 + rng.below((k - i) as u64) as usize).min(k - 1) };
            children.push(c);
        }
        let mut count = 0;
        let mut extra = 0;
        if (4..=9).contains(&fmt) {
            count = 1 + rng.below(3) as usize;
            extra = 3 + count * if fmt == 5 || fmt == 7 || fmt == 9 { 10 } else { 6 };
        }
        if fmt == 12 || fmt == 13 {
            extra = if fmt == 13 { 28 } else { 24 };
        }
        // For fmt 13 the variation base lives inside the affine table (at +24) and is always present.
        let var_forced = fmt == 13 || var;
        let vb = if rng.chance(10) { 0xFFFF_FFFF } else { rng.below(8) as u32 };
        let _ = var_forced;
        nodes.push(Node { fmt, children, var: var || fmt == 13, vb, count, total: fixed + extra, off: 0 });
    }
    // Lay out paints after a 34-byte COLR header (v1) and the base/layer/clip lists.
    let paint_base_guess = 0usize; // computed below; offsets are relative to paint start
    let _ = paint_base_guess;
    let mut cur = 0usize;
    for n in nodes.iter_mut() {
        n.off = cur;
        cur += n.total;
    }
    let paints_len = cur;

    // Layer list: a few random node references.
    let layer_refs: Vec<usize> = (0..(1 + rng.below(4) as usize)).map(|_| rng.below(k as u64) as usize).collect();
    let clip_glyph_count = rng.below(4) as usize;

    let mut paints = vec![0u8; paints_len];
    for i in 0..k {
        let (fmt, var, vb, count, off, children, total) = {
            let n = &nodes[i];
            (n.fmt, n.var, n.vb, n.count, n.off, n.children.clone(), n.total)
        };
        let _ = total;
        let (fixed, vpos) = fixed_size(fmt);
        paints[off] = fmt;
        // Deterministic per-node field values come from the shared rng below via a pre-drawn list.
        let rel_child = |c: usize| (nodes[c].off - off) as u32;
        let vals: Vec<i64> = (0..12).map(|j| (off as i64 * 31 + j * 17 + i as i64 * 7) % 4000 - 2000).collect();
        let _ = vals;
        match fmt {
            1 => {
                paints[off + 1] = layer_refs.len() as u8;
                paints[off + 2..off + 6].copy_from_slice(&0u32.to_be_bytes());
            }
            2 | 3 => {
                paints[off + 1..off + 3].copy_from_slice(&((i % 5) as u16).to_be_bytes());
                paints[off + 3..off + 5].copy_from_slice(&(((i as i16) * 3000) - 6000).to_be_bytes());
            }
            4..=9 => {
                let cl = off + fixed;
                let rel = (cl - off) as u32;
                pu24_at(&mut paints, off + 1, rel);
            }
            10 => {
                pu24_at(&mut paints, off + 1, rel_child(children[0]));
                paints[off + 4..off + 6].copy_from_slice(&((i % GLYPHS as usize) as u16).to_be_bytes());
            }
            11 => {
                paints[off + 1..off + 3].copy_from_slice(&((i % GLYPHS as usize) as u16).to_be_bytes());
            }
            12 | 13 => {
                pu24_at(&mut paints, off + 1, rel_child(children[0]));
                pu24_at(&mut paints, off + 4, (fixed) as u32);
            }
            14..=31 => {
                pu24_at(&mut paints, off + 1, rel_child(children[0]));
            }
            32 => {
                pu24_at(&mut paints, off + 1, rel_child(children[0]));
                paints[off + 4] = (i % 28) as u8;
                pu24_at(&mut paints, off + 5, rel_child(children[1]));
            }
            _ => {}
        }
        let _ = (var, vb, count, vpos);
    }
    let _ = &layer_refs;
    // Fill the remaining fields with random data, and build the trailing color lines/affines.
    for i in 0..k {
        let (fmt, var, vb, count, off) = {
            let n = &nodes[i];
            (n.fmt, n.var, n.vb, n.count, n.off)
        };
        let (fixed, vpos) = fixed_size(fmt);
        let data_end = off + nodes[i].total;
        let _ = data_end;
        // Random numeric fields at fixed offsets, by format.
        let rnd = |rng: &mut Rng, lo: i64, hi: i64| rng.range(lo, hi);
        let mut local = Rng(0x9E37_79B9 ^ (i as u64) ^ ((fmt as u64) << 8) ^ (off as u64));
        let ranges_i16: Vec<usize> = match fmt {
            2 | 3 => vec![3],
            4 | 5 => vec![4, 6, 8, 10, 12, 14],
            6 | 7 => vec![4, 6, 10, 12],
            8 | 9 => vec![4, 6],
            14 | 15 => vec![4, 6],
            16 | 17 => vec![4, 6],
            18 | 19 => vec![4, 6, 8, 10],
            _ => vec![],
        };
        for pos in ranges_i16 {
            let v = rnd(&mut local, -2500, 2500) as i16;
            paints[off + pos..off + pos + 2].copy_from_slice(&v.to_be_bytes());
        }
        match fmt {
            4..=9 => {
                // Radial/sweep radii and angles are unsigned or F2Dot14; keep them in range.
                if fmt == 6 || fmt == 7 {
                    paints[off + 8..off + 10].copy_from_slice(&(rnd(&mut local, 0, 2000) as u16).to_be_bytes());
                    paints[off + 14..off + 16].copy_from_slice(&(rnd(&mut local, 0, 2000) as u16).to_be_bytes());
                }
                if fmt == 8 || fmt == 9 {
                    for pos in [8usize, 10] {
                        paints[off + pos..off + pos + 2].copy_from_slice(&(rnd(&mut local, -32768, 32767) as i16).to_be_bytes());
                    }
                }
                // Color line.
                let cl = off + fixed;
                let stride = if fmt == 5 || fmt == 7 || fmt == 9 { 10 } else { 6 };
                paints[cl] = rnd(&mut local, 0, 2) as u8;
                paints[cl + 1..cl + 3].copy_from_slice(&(count as u16).to_be_bytes());
                for s in 0..count {
                    let base = cl + 3 + s * stride;
                    paints[base..base + 2].copy_from_slice(&(rnd(&mut local, -4000, 20000) as i16).to_be_bytes());
                    let pal = if local.chance(10) { 0xFFFF } else { rnd(&mut local, 0, 4) as u16 };
                    paints[base + 2..base + 4].copy_from_slice(&pal.to_be_bytes());
                    paints[base + 4..base + 6].copy_from_slice(&(rnd(&mut local, -8000, 20000) as i16).to_be_bytes());
                    if stride == 10 {
                        paints[base + 6..base + 10].copy_from_slice(&vb_or_none(&mut local, vb).to_be_bytes());
                    }
                }
            }
            12 | 13 => {
                // Affine: 6 Fixed values, then the variation base for fmt 13.
                let t = off + fixed;
                let vals = [65_536i32, 0, 0, 65_536, 0, 0];
                for (j, v) in vals.iter().enumerate() {
                    let jitter = rnd(&mut local, -20000, 20000) as i32;
                    let x = if j == 0 || j == 3 { v + jitter } else { jitter / 2 };
                    paints[t + j * 4..t + j * 4 + 4].copy_from_slice(&x.to_be_bytes());
                }
                if fmt == 13 {
                    set32(&mut paints, t + 24, vb_or_none(&mut local, vb));
                }
            }
            _ => {}
        }
        if let Some(vp) = vpos {
            set32(&mut paints, off + vp, vb_or_none(&mut local, vb));
        }
    }

    // Colour-line stop indices referencing palette entries are checked by the painter only.
    let mut tables: Vec<(u32, Vec<u8>)> = Vec::new();
    // Base glyph list: a random subset of glyphs points at random nodes.
    let mut bgl = Vec::new();
    let mut bgl_recs: Vec<(u16, usize)> = Vec::new();
    for g in 1..GLYPHS {
        if local_pick(rng, 55) {
            bgl_recs.push((g, rng.below(k as u64) as usize));
        }
    }
    pu32(&mut bgl, bgl_recs.len() as u32);
    let bgl_hdr = 0usize;
    let _ = bgl_hdr;
    // Layout of the whole table: header(34) | bgl | layers | clips | ivs | paints.
    let bgl_len = 4 + bgl_recs.len() * 6;
    let ll_len = 4 + layer_refs.len() * 4;
    let mut clip_bytes: Vec<u8> = Vec::new();
    if clip_glyph_count > 0 {
        let mut c = vec![1u8];
        pu32(&mut c, clip_glyph_count as u32);
        let mut boxes = Vec::new();
        let mut box_off = 5 + clip_glyph_count * 7;
        for j in 0..clip_glyph_count {
            let start = (1 + j) as u16;
            pu16(&mut c, start);
            pu16(&mut c, start);
            pu24(&mut c, box_off as u32);
            let fmt2 = j % 2 == 1;
            let mut bx = vec![if fmt2 { 2u8 } else { 1u8 }];
            for _ in 0..4 {
                pi16(&mut bx, rng.range(-100, 1000) as i16);
            }
            if fmt2 {
                pu32(&mut bx, 0);
            }
            box_off += bx.len();
            boxes.push(bx);
        }
        for bx in boxes {
            c.extend_from_slice(&bx);
        }
        clip_bytes = c;
    }
    let cl_len = clip_bytes.len();
    let bgl_off = 34usize;
    let ll_off = bgl_off + bgl_len;
    let cl_off = ll_off + ll_len;
    let ivs_off = cl_off + cl_len;
    let mut ivs = Vec::new();
    pu16(&mut ivs, 1);
    pu32(&mut ivs, 12);
    pu16(&mut ivs, 1);
    pu32(&mut ivs, 22);
    for v in [1i16, 1, 0, 16_384, 16_384, DELTAS as i16, 1, 1, 0] {
        pi16(&mut ivs, v);
    }
    for _ in 0..DELTAS {
        pi16(&mut ivs, rng.range(-300, 300) as i16);
    }
    let paint_base = ivs_off + ivs.len();

    let mut table = vec![0u8; 34];
    set_u16(&mut table, 0, 1);
    set32(&mut table, 14, bgl_off as u32);
    set32(&mut table, 18, ll_off as u32);
    set32(&mut table, 22, if cl_len > 0 { cl_off as u32 } else { 0 });
    set32(&mut table, 26, 0);
    set32(&mut table, 30, ivs_off as u32);
    // BaseGlyphList
    let mut b = Vec::new();
    pu32(&mut b, bgl_recs.len() as u32);
    for (g, n) in &bgl_recs {
        pu16(&mut b, *g);
        pu32(&mut b, (paint_base + nodes[*n].off - bgl_off) as u32);
    }
    table.extend_from_slice(&b);
    // LayerList
    let mut l = Vec::new();
    pu32(&mut l, layer_refs.len() as u32);
    for n in &layer_refs {
        pu32(&mut l, (paint_base + nodes[*n].off - ll_off) as u32);
    }
    table.extend_from_slice(&l);
    table.extend_from_slice(&clip_bytes);
    table.extend_from_slice(&ivs);
    table.extend_from_slice(&paints);
    let _ = bgl;
    tables.push((0x434F_4C52, table));
    let glyph_tables = base_tables(&glyphs);
    tables.extend(glyph_tables);
    build_sfnt(tables)
}

fn local_pick(rng: &mut Rng, pct: u64) -> bool {
    rng.chance(pct)
}

fn vb_or_none(rng: &mut Rng, vb: u32) -> u32 {
    if vb == 0xFFFF_FFFF || rng.chance(5) {
        0xFFFF_FFFF
    } else {
        vb
    }
}

fn set_u16(o: &mut [u8], pos: usize, v: u16) {
    o[pos..pos + 2].copy_from_slice(&v.to_be_bytes());
}

fn pu24_at(o: &mut [u8], pos: usize, v: u32) {
    o[pos] = (v >> 16) as u8;
    o[pos + 1] = (v >> 8) as u8;
    o[pos + 2] = v as u8;
}

fn bits(x: f32) -> u32 {
    x.to_bits()
}

fn stops_text(stops: &[rune_font::ColorStop]) -> String {
    let mut s = String::from("[");
    for st in stops {
        write!(s, "{}:{}:{} ", bits(st.stop_offset), st.palette_index, bits(st.alpha)).unwrap();
    }
    s.push(']');
    s
}

fn extend_text(e: rune_font::Extend) -> u8 {
    e as u8
}

fn brush_text(b: &Brush) -> String {
    match b {
        Brush::Solid { palette_index, alpha } => format!("S {} {}", palette_index, bits(*alpha)),
        Brush::LinearGradient { p0, p1, color_stops, extend } => format!(
            "Lin {} {} {} {} {} {}",
            bits(p0.x), bits(p0.y), bits(p1.x), bits(p1.y), stops_text(color_stops), extend_text(*extend)
        ),
        Brush::RadialGradient { c0, r0, c1, r1, color_stops, extend } => format!(
            "Rad {} {} {} {} {} {} {} {}",
            bits(c0.x), bits(c0.y), bits(*r0), bits(c1.x), bits(c1.y), bits(*r1), stops_text(color_stops), extend_text(*extend)
        ),
        Brush::SweepGradient { c0, start_angle, end_angle, color_stops, extend } => format!(
            "Swp {} {} {} {} {} {}",
            bits(c0.x), bits(c0.y), bits(*start_angle), bits(*end_angle), stops_text(color_stops), extend_text(*extend)
        ),
    }
}

fn tr_text(t: &Affine2D) -> String {
    format!("{} {} {} {} {} {}", bits(t.xx), bits(t.yx), bits(t.xy), bits(t.yy), bits(t.dx), bits(t.dy))
}

#[derive(Default)]
struct Rec {
    out: Vec<String>,
}

impl ColorPainter for Rec {
    fn push_transform(&mut self, t: Affine2D) {
        self.out.push(format!("T {}", tr_text(&t)));
    }
    fn pop_transform(&mut self) {
        self.out.push("pT".into());
    }
    fn push_clip_glyph(&mut self, g: GlyphId) {
        self.out.push(format!("cg {}", g.0));
    }
    fn push_clip_box(&mut self, c: ClipBox) {
        self.out.push(format!("cb {} {} {} {}", bits(c.x_min), bits(c.y_min), bits(c.x_max), bits(c.y_max)));
    }
    fn pop_clip(&mut self) {
        self.out.push("pc".into());
    }
    fn fill(&mut self, b: Brush<'_>) {
        self.out.push(format!("F {}", brush_text(&b)));
    }
    fn fill_glyph(&mut self, g: GlyphId, t: Option<Affine2D>, b: Brush<'_>) {
        let tt = match t {
            Some(t) => format!("t {}", tr_text(&t)),
            None => "-".into(),
        };
        self.out.push(format!("G {} {} {}", g.0, tt, brush_text(&b)));
    }
    fn push_layer(&mut self, m: CompositeMode) {
        self.out.push(format!("L {}", m as u8));
    }
    fn pop_layer(&mut self) {
        self.out.push("pL".into());
    }
}

fn err_name(msg: &str) -> String {
    let _ = msg;
    String::new()
}

fn main() {
    let dir = std::env::args().nth(1).expect("usage: color_oracle <work-dir>");
    let mut rng = Rng(0x00C0_FFEE);
    let coords_sets: Vec<Vec<i16>> = vec![vec![], vec![16_384], vec![-8_192], vec![4_000], vec![-12_000]];
    let mut stdout = String::new();
    for f in 0..FONTS {
        let bytes = build_font(&mut rng);
        std::fs::File::create(format!("{dir}/f{f}.bin")).unwrap().write_all(&bytes).unwrap();
        let font = FontRef::from_data(&bytes).expect("fixture parses");
        for gid in 0..GLYPHS {
            for coords in &coords_sets {
                let f2: Vec<rune_font::F2Dot14> = coords.iter().map(|&c| rune_font::F2Dot14(c)).collect();
                let mut rec = Rec::default();
                let res = Colr::paint_glyph(&font, GlyphId(gid), &f2, &mut rec);
                let status = match res {
                    Ok(true) => "ok".to_string(),
                    Ok(false) => "none".to_string(),
                    Err(e) => format!("err {:?}", e),
                };
                writeln!(stdout, "f{f} g{gid} c{:?} {status}", coords).unwrap();
                for line in &rec.out {
                    writeln!(stdout, "  {line}").unwrap();
                }
                for ppem in [None, Some(48.0f32)] {
                    let b = Colr::glyph_bounds(&font, GlyphId(gid), ppem, &f2);
                    match b {
                        Some(r) => writeln!(stdout, "  bounds {} {} {} {}", bits(r.x_min), bits(r.y_min), bits(r.x_max), bits(r.y_max)).unwrap(),
                        None => writeln!(stdout, "  bounds none").unwrap(),
                    }
                }
            }
        }
    }
    let _ = err_name("");
    print!("{stdout}");
}
