// Rust reference for crates/rune_text_raster/golden/outline/build_golden.mojo.
// Usage: outline-golden <font.ttf> <section>; section is "glyph", "synth" or "bounded".
use rune_font::FontRef;
use rune_font::GlyphScratch;
use rune_shape::PathBudget;
use rune_svg::{Command, Point};
use rune_text_raster::outline::build::{BuildScratch, build_bounded_closed, build_into_with_scratch};
use rune_text_raster::outline::{Hinting, extract_commands_into};
use std::io::Write;

struct Lcg(u64);
impl Lcg {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        self.0 >> 33
    }
    fn coord(&mut self) -> f32 {
        ((self.next() % 801) as f32 - 400.0) / 4.0
    }
    fn point(&mut self) -> Point {
        let x = self.coord();
        let y = self.coord();
        Point { x, y }
    }
}

fn synth(seed: u64) -> Vec<Command> {
    let mut r = Lcg(seed);
    let mut out = Vec::new();
    let contours = 1 + r.next() % 3;
    for _ in 0..contours {
        let p = r.point();
        out.push(Command::MoveTo(p));
        let segs = 1 + r.next() % 6;
        for _ in 0..segs {
            match r.next() % 4 {
                0 | 3 => out.push(Command::LineTo(r.point())),
                1 => {
                    let c = r.point();
                    out.push(Command::QuadTo(c, r.point()));
                }
                _ => {
                    let c1 = r.point();
                    let c2 = r.point();
                    out.push(Command::CurveTo(c1, c2, r.point()));
                }
            }
        }
        if r.next() % 3 != 0 {
            out.push(Command::Close);
        }
    }
    out
}

fn fnv(texels: &[[u32; 4]]) -> u64 {
    let mut h: u64 = 0xcbf29ce484222325;
    for t in texels {
        for &w in t {
            for b in w.to_le_bytes() {
                h ^= b as u64;
                h = h.wrapping_mul(0x100000001b3);
            }
        }
    }
    h
}

fn dump(out: &mut impl Write, texels: &[[u32; 4]]) {
    for t in texels {
        writeln!(out, "{:08x} {:08x} {:08x} {:08x}", t[0], t[1], t[2], t[3]).unwrap();
    }
}

fn bits4(b: [f32; 4]) -> String {
    format!("{:08x} {:08x} {:08x} {:08x}", b[0].to_bits(), b[1].to_bits(), b[2].to_bits(), b[3].to_bits())
}

fn mojo_bool(value: bool) -> &'static str {
    if value { "True" } else { "False" }
}

fn fnv_bytes(bytes: &[u8]) -> u64 {
    let mut h: u64 = 0xcbf29ce484222325;
    for &b in bytes {
        h ^= b as u64;
        h = h.wrapping_mul(0x100000001b3);
    }
    h
}

fn texel_bytes(texels: &[[u32; 4]]) -> Vec<u8> {
    let mut v = Vec::with_capacity(texels.len() * 16);
    for t in texels {
        for w in t {
            v.extend_from_slice(&w.to_le_bytes());
        }
    }
    v
}

fn store_section(out: &mut impl Write) {
    use rune_text_raster::outline::OutlineStore;
    use rune_text_raster::outline::store::{Found, Key, OutlineBacking};
    use rune_text_raster::outline::build::Built;
    let mut st = OutlineStore::empty();
    let mut r = Lcg(12345);
    let mut bs = BuildScratch::new();
    for step in 0..4000u32 {
        let op = r.next() % 12;
        match op {
            0..=3 => {
                let key = Key {
                    font: r.next() % 3,
                    index: 0,
                    glyph: (r.next() % 40) as u32,
                    coords: 0,
                    skew: 0,
                    hinted: 0,
                };
                let seed = r.next() % 500 + 1;
                let cmds = synth(seed);
                let found = st.glyph(key, || {
                    let mut texels = Vec::new();
                    build_into_with_scratch(cmds.iter().copied(), 1.0, 0.0, &mut bs, &mut texels)
                        .map(|bbox| Built { texels, bbox, upem: 1000.0 })
                });
                match found {
                    Found::Outline(g) => writeln!(out, "I O {} {} {}", g.record, bits4(g.bbox), g.upem.to_bits()).unwrap(),
                    Found::Empty => writeln!(out, "I E").unwrap(),
                    Found::Full => writeln!(out, "I F").unwrap(),
                }
            }
            4 => {
                let key = Key { font: r.next() % 3, index: 0, glyph: (r.next() % 40) as u32, coords: 0, skew: 0, hinted: 0 };
                st.record_empty(key);
                writeln!(out, "R").unwrap();
            }
            5 => {
                let mut values = [0.0f64; 11];
                for v in values.iter_mut() {
                    *v = (r.next() % 7) as f64 * 0.5;
                }
                let at = st.hint(values);
                writeln!(out, "H {at}").unwrap();
            }
            6 => {
                let pinned = r.next() % 2 == 0;
                writeln!(out, "F {}", mojo_bool(st.begin_frame(pinned))).unwrap();
            }
            7 => {
                let b = if r.next() % 2 == 0 { OutlineBacking::Gpu } else { OutlineBacking::Cpu };
                writeln!(out, "B {}", mojo_bool(st.set_backing(b))).unwrap();
            }
            8 => {
                st.drain_dirty_rects(|x, y, w, h, bytes| {
                    writeln!(out, "D {x} {y} {w} {h} {:016x}", fnv_bytes(bytes)).unwrap();
                });
            }
            9 => match st.take_dirty() {
                Some((y0, bytes)) => writeln!(out, "T {y0} {:016x}", fnv_bytes(bytes)).unwrap(),
                None => writeln!(out, "T none").unwrap(),
            },
            10 => writeln!(out, "V {}", mojo_bool(st.invalidate())).unwrap(),
            _ => {
                if r.next() % 4 == 0 {
                    let rows = (r.next() % 8 + 1) as u32;
                    st.limit_rows(rows);
                    writeln!(out, "L {rows}").unwrap();
                } else {
                    st.trim_unused();
                    writeln!(out, "U").unwrap();
                }
            }
        }
        if step % 97 == 0 {
            st.release();
            writeln!(out, "X").unwrap();
        } else if step % 131 == 0 {
            st.release_keeping_backing();
            writeln!(out, "K").unwrap();
        }
        let rec = (r.next() % (st.used_len() as u64 + 3)) as u32;
        let hint = if r.next() % 2 == 0 { 0 } else { (r.next() % (st.used_len() as u64 + 3)) as u32 };
        writeln!(out, "C {}", mojo_bool(st.has_cpu_record(rec, hint))).unwrap();
        let digest = if st.gpu_uploaded_texels() == 0 {
            format!("{:016x}", fnv_bytes(&texel_bytes(st.used_texels())))
        } else {
            "-".to_string()
        };
        writeln!(
            out,
            "S used {} base {} glyphs {} empty {} full {} gen {} rows {} dirty {} digest {}",
            st.used_len(),
            st.gpu_uploaded_texels(),
            st.glyphs.len(),
            st.empty_glyphs,
            mojo_bool(st.full),
            st.generation(),
            st.rows(),
            mojo_bool(st.has_dirty_texels()),
            digest
        )
        .unwrap();
    }
}

fn fill_section(path: &str, out: &mut impl Write) {
    use rune_text_raster::outline::{Outline, coverage, extract, fill_mask};
    use rune_text_raster::outline::OutlineStore;
    use rune_text_raster::outline::store::{Found, Key};
    use rune_paint::atlas::Fill;
    let data = std::fs::read(path).unwrap();
    let font = FontRef::from_data(&data).unwrap();
    let upem = font.head().unwrap().units_per_em;
    let num = font.maxp().unwrap().num_glyphs;
    let mut store = OutlineStore::empty();
    let mut records: Vec<Option<(u32, [f32; 4])>> = Vec::new();
    for gid in 0..num {
        let key = Key { font: 1, index: 0, glyph: gid as u32, coords: 0, skew: 0, hinted: 0 };
        let found = store.glyph(key, || extract(&font, 1, 0, &[], gid, 0, Hinting::None));
        match found {
            Found::Outline(g) => records.push(Some((g.record, g.bbox))),
            _ => records.push(None),
        }
        let _ = upem;
    }
    let upem_f = upem as f32;
    for (gid, rec) in records.iter().enumerate() {
        if gid % 4 != 0 {
            continue;
        }
        let Some((record, bbox)) = *rec else { continue };
        for &size in &[9u32, 13, 17, 24, 36] {
            for phase in 0..4u32 {
                for &cov in &[0u32, 3, 5] {
                    for &rad in &[0.0f32, 0.5] {
                        let x = phase as f32 / 4.0;
                        let o = Outline { pen: [x, 0.0], scale: size as f32 / upem_f, zoom: 1.0, record, hint: 0, radius: rad, coverage: cov };
                        let r = o.rect(bbox);
                        let l = r[0].floor();
                        let t = r[1].floor();
                        let mut w = ((r[0] + r[2]).ceil() - l) as u32;
                        let h = ((r[1] + r[3]).ceil() + 1.0 - t) as u32;
                        if cov != 0 {
                            w *= 3;
                        }
                        let mut v = Vec::new();
                        fill_mask(&store, &Fill { record, hint: 0, scale: o.scale, radius: rad, pen: [x - l, -t], coverage: cov }, [0, 0], w, h, &mut v);
                        writeln!(out, "F {gid} {size} {phase} {cov} {:08x} {} {} {w} {h} {:016x}", rad.to_bits(), l as i64, t as i64, fnv_bytes(&v)).unwrap();
                        if gid % 40 == 0 {
                            for chunk in v.chunks(w as usize) {
                                let line: Vec<String> = chunk.iter().map(|b| format!("{b:02x}")).collect();
                                writeln!(out, "{}", line.join("")).unwrap();
                            }
                        }
                    }
                }
            }
        }
    }
    // Coverage of individual points, the CPU path for glyphs drawn from outlines.
    for (gid, rec) in records.iter().enumerate() {
        if gid % 9 != 0 {
            continue;
        }
        let Some((record, bbox)) = *rec else { continue };
        for &rad in &[0.0f32, 0.3] {
            for iy in 0..7 {
                for ix in 0..7 {
                    let local = [bbox[0] / upem_f * 0.0 + (ix as f32 - 3.0) * 0.6 * (bbox[2] - bbox[0]) / 12.0, (iy as f32 - 3.0) * 0.6 * (bbox[3] - bbox[1]) / 12.0];
                    let c = coverage(&store, record, 0, local, 0.02, rad, 0.5);
                    writeln!(out, "V {gid} {:08x} {:08x} {:08x}", local[0].to_bits(), local[1].to_bits(), c.to_bits()).unwrap();
                }
            }
        }
    }
}

fn shared_section(path: &str, out: &mut impl Write) {
    use rune_text_raster::outline::{Outline, extract, fill_shared, share_rows};
    use rune_text_raster::outline::OutlineStore;
    use rune_text_raster::outline::store::{Found, Key};
    use rune_paint::atlas::{Fill, QueuedFill};
    let data = std::fs::read(path).unwrap();
    let font = FontRef::from_data(&data).unwrap();
    let upem = font.head().unwrap().units_per_em;
    let num = font.maxp().unwrap().num_glyphs;
    let mut store = OutlineStore::empty();
    let mut records: Vec<Option<(u32, [f32; 4])>> = Vec::new();
    for gid in 0..num {
        let key = Key { font: 1, index: 0, glyph: gid as u32, coords: 0, skew: 0, hinted: 0 };
        match store.glyph(key, || extract(&font, 1, 0, &[], gid, 0, Hinting::None)) {
            Found::Outline(g) => records.push(Some((g.record, g.bbox))),
            _ => records.push(None),
        }
    }
    let upem_f = upem as f32;
    let mut fills: Vec<QueuedFill> = Vec::new();
    for (gid, rec) in records.iter().enumerate() {
        if gid % 4 != 0 {
            continue;
        }
        let Some((record, bbox)) = *rec else { continue };
        for &size in &[12u32, 24] {
            for &cov in &[0u32, 5] {
                for phase in 0..4u32 {
                    let x = phase as f32 / 4.0;
                    let o = Outline { pen: [x, 0.0], scale: size as f32 / upem_f, zoom: 1.0, record, hint: 0, radius: 0.25, coverage: cov };
                    let r = o.rect(bbox);
                    let l = r[0].floor();
                    let t = r[1].floor();
                    let w = (((r[0] + r[2]).ceil() - l) as u32).max(1);
                    let h = (((r[1] + r[3]).ceil() + 1.0 - t) as u32).max(1);
                    let w = if cov != 0 { w * 3 } else { w };
                    fills.push(QueuedFill {
                        rect: [phase * 4, phase % 2, w, h],
                        fill: Fill { record, hint: 0, scale: o.scale, radius: 0.25, pen: [x - l, -t], coverage: cov },
                    });
                }
            }
        }
    }
    let groups = share_rows(&fills);
    writeln!(out, "groups {}", groups.len()).unwrap();
    for group in &groups {
        let idx: Vec<String> = group.iter().map(|v| v.to_string()).collect();
        writeln!(out, "G {}", idx.join(" ")).unwrap();
        let mut outs: Vec<Vec<u8>> = vec![Vec::new(); group.len()];
        fill_shared::<rune_text_raster::outline::F8>(&store, &fills, group, &mut outs, None);
        for v in &outs {
            writeln!(out, "M {:016x} {}", fnv_bytes(v), v.len()).unwrap();
        }
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let mut out = std::io::BufWriter::new(std::io::stdout());
    match args[2].as_str() {
        "glyph" => {
            let data = std::fs::read(&args[1]).unwrap();
            let font = FontRef::from_data(&data).unwrap();
            let upem = font.head().unwrap().units_per_em;
            let num = font.maxp().unwrap().num_glyphs;
            let hintings = [
                Hinting::None,
                Hinting::TrueType(10.0),
                Hinting::TrueType(16.0),
                Hinting::Auto(12.0),
                Hinting::Vertical(16.0),
                Hinting::Mono(24.0),
            ];
            let mut bs = BuildScratch::new();
            let mut cmds = Vec::new();
            let mut loc = Vec::new();
            let mut gs = GlyphScratch::new();
            for gid in 0..num {
                for (hi, &h) in hintings.iter().enumerate() {
                    for &skew in &[0u8, 12u8] {
                        cmds.clear();
                        let unit = extract_commands_into(&font, 1, 0, &[], gid, upem, h, &mut cmds, &mut loc, &mut gs);
                        let lean = if skew == 0 { 0.0 } else { (skew as f64).to_radians().tan() };
                        let mut texels: Vec<[u32; 4]> = Vec::new();
                        let res = match unit {
                            Some(u) => build_into_with_scratch(cmds.iter().copied(), u, lean, &mut bs, &mut texels),
                            None => None,
                        };
                        match res {
                            Some(bbox) => {
                                writeln!(out, "G {gid} {hi} {skew} ok {} {} {:016x}", bits4(bbox), texels.len(), fnv(&texels)).unwrap();
                                if gid % 53 == 0 {
                                    dump(&mut out, &texels);
                                }
                            }
                            None => writeln!(out, "G {gid} {hi} {skew} none").unwrap(),
                        }
                    }
                }
            }
        }
        "synth" => {
            let mut bs = BuildScratch::new();
            for seed in 1..=3000u64 {
                let cmds = synth(seed);
                let lean = [0.0, 0.25, -0.5][(seed % 3) as usize];
                let unit = [1.0, 0.5, 0.125][(seed % 2) as usize];
                let mut texels = Vec::new();
                let res = build_into_with_scratch(cmds.iter().copied(), unit, lean, &mut bs, &mut texels);
                match res {
                    Some(bbox) => {
                        writeln!(out, "S {seed} ok {} {}", bits4(bbox), texels.len()).unwrap();
                        dump(&mut out, &texels);
                    }
                    None => writeln!(out, "S {seed} none").unwrap(),
                }
            }
        }
        "bounded" => {
            let budgets = [
                PathBudget::default(),
                PathBudget {
                    max_curves_per_band: 4,
                    max_total_curves: 40,
                    max_projected_area_px: 512.0 * 512.0,
                    max_record_texels: 4096,
                    min_store_headroom_texels: 0,
                },
                PathBudget {
                    max_curves_per_band: 24,
                    max_total_curves: 256,
                    max_projected_area_px: 100.0,
                    max_record_texels: 4096,
                    min_store_headroom_texels: 0,
                },
                PathBudget {
                    max_curves_per_band: 24,
                    max_total_curves: 256,
                    max_projected_area_px: 512.0 * 512.0,
                    max_record_texels: 30,
                    min_store_headroom_texels: 0,
                },
            ];
            for seed in 1..=1500u64 {
                let cmds = synth(seed);
                let tol = [0.1, 0.5, 0.01][(seed % 3) as usize];
                let scale = [1.0f32, 0.5, 2.0][(seed % 3) as usize];
                let b = &budgets[(seed % 4) as usize];
                match build_bounded_closed(cmds.iter().copied(), tol, scale, b) {
                    Ok(built) => {
                        let s = built.stats;
                        writeln!(out, "B {seed} ok {} {} {} {} {}", bits4(built.built.bbox), s.band_count, s.total_curves, s.max_curves_in_band, s.texel_count).unwrap();
                        dump(&mut out, &built.built.texels);
                    }
                    Err(reason) => writeln!(out, "B {seed} err {}", reason as i32).unwrap(),
                }
            }
        }
        "store" => store_section(&mut out),
        "fill" => fill_section(&args[1], &mut out),
        "shared" => shared_section(&args[1], &mut out),
        _ => panic!("unknown section"),
    }
}
