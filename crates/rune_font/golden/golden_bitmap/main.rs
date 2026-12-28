// Rust oracle for the bitmap port (sbix, CBLC/CBDT, EBLC/EBDT, SVG, select_bitmap_glyph).
// Usage: bitmap_oracle <work-dir> <emoji-ttc-path>
// Writes synthetic fonts f<N>.bin and cases.txt into <work-dir>, then prints the Rust results.
// Mojo reads the same fixtures and cases; the outputs must match exactly.
use std::fmt::Write as _;
use std::io::Write as _;

use rune_font::{
    BitmapData, BitmapDataFormat, BitmapFormat, BitmapGlyph, BitmapOrigin, FontRef, GlyphId,
    SbixStrike, SelectedBitmap, Svg, Tag, select_bitmap_glyph,
};

struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        self.0 = self
            .0
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        self.0 >> 33
    }
    fn below(&mut self, n: u64) -> u64 {
        self.next() % n
    }
    fn chance(&mut self, percent: u64) -> bool {
        self.below(100) < percent
    }
}

fn put_u16(o: &mut Vec<u8>, v: u16) {
    o.extend_from_slice(&v.to_be_bytes());
}
fn put_i16(o: &mut Vec<u8>, v: i16) {
    o.extend_from_slice(&v.to_be_bytes());
}
fn put_u32(o: &mut Vec<u8>, v: u32) {
    o.extend_from_slice(&v.to_be_bytes());
}

fn fake_png(rng: &mut Rng, w: u32, h: u32) -> Vec<u8> {
    let mut p = vec![0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A];
    put_u32(&mut p, 13);
    p.extend_from_slice(b"IHDR");
    put_u32(&mut p, w);
    put_u32(&mut p, h);
    p.extend_from_slice(&[8, 6, 0, 0, 0]);
    let extra = rng.below(40) as usize;
    for _ in 0..extra {
        p.push(rng.below(256) as u8);
    }
    p
}

fn random_bytes(rng: &mut Rng, n: usize) -> Vec<u8> {
    (0..n).map(|_| rng.below(256) as u8).collect()
}

// Glyph-level payload for one embedded bitmap glyph.
fn embedded_glyph(rng: &mut Rng, image_format: u16, bit_depth: u8) -> Vec<u8> {
    let h = rng.below(12) as u8;
    let w = rng.below(12) as u8;
    let small = |b: &mut Vec<u8>| {
        b.extend_from_slice(&[h, w, 2, 3, 4]);
    };
    let big = |b: &mut Vec<u8>| {
        b.extend_from_slice(&[h, w, 2, 3, 4, 5, 6, 7]);
    };
    let byte_aligned = ((w as usize * bit_depth as usize).div_ceil(8)) * h as usize;
    let bit_aligned = (h as usize * w as usize * bit_depth as usize).div_ceil(8);
    let bits = |rng: &mut Rng, aligned: bool| {
        let need = if aligned { byte_aligned } else { bit_aligned };
        let extra = rng.below(3) as usize;
        let mut n = need + extra;
        if rng.chance(8) && n > 0 {
            n -= 1;
        }
        random_bytes(rng, n)
    };
    let mut b = Vec::new();
    match image_format {
        1 => {
            small(&mut b);
            b.extend(bits(rng, true));
        }
        2 => {
            small(&mut b);
            b.extend(bits(rng, false));
        }
        5 => b.extend(bits(rng, false)),
        6 => {
            big(&mut b);
            b.extend(bits(rng, true));
        }
        7 => {
            big(&mut b);
            b.extend(bits(rng, false));
        }
        17 => {
            small(&mut b);
            let png = fake_png(rng, w as u32, h as u32);
            put_u32(&mut b, png.len() as u32);
            b.extend(png);
        }
        18 => {
            big(&mut b);
            let png = fake_png(rng, w as u32, h as u32);
            put_u32(&mut b, png.len() as u32);
            b.extend(png);
        }
        19 => {
            let png = fake_png(rng, w as u32, h as u32);
            put_u32(&mut b, png.len() as u32);
            b.extend(png);
        }
        _ => unreachable!(),
    }
    b
}

// Builds a CBLC/EBLC + CBDT/EBDT pair. `major` is 3 for CBLC/CBDT and 2 for EBLC/EBDT.
fn gen_bitmap_pair(rng: &mut Rng, num_glyphs: u16, major: u16) -> (Vec<u8>, Vec<u8>) {
    let mut cbdt = Vec::new();
    put_u16(&mut cbdt, major);
    put_u16(&mut cbdt, 0);
    let num_sizes = 1 + rng.below(3) as u32;
    let mut strikes_bytes: Vec<Vec<u8>> = Vec::new();
    let mut strike_headers: Vec<[u8; 48]> = Vec::new();
    let mut strike_tables_len = 0usize;
    for _ in 0..num_sizes {
        let ppem = [8u8, 9, 16, 17, 32, 48, 109, 200][rng.below(8) as usize];
        let bit_depth = [1u8, 2, 4, 8, 32][rng.below(5) as usize];
        let flags = rng.below(256) as u8;
        let mut subtables: Vec<Vec<u8>> = Vec::new();
        let mut records: Vec<(u16, u16, u32)> = Vec::new();
        let mut first_all = u16::MAX;
        let mut last_all = 0u16;
        let mut start = rng.below(num_glyphs as u64) as u16;
        let chunks = 1 + rng.below(3);
        for _ in 0..chunks {
            if start >= num_glyphs {
                break;
            }
            let len = 1 + rng.below(8) as u16;
            let last = (start + len - 1).min(num_glyphs - 1);
            let idx_fmt = 1 + rng.below(5) as u16;
            let fixed = idx_fmt == 2 || idx_fmt == 5;
            let image_fmt: u16 = if fixed {
                [1u16, 2, 5, 6, 7, 17, 18, 19][rng.below(8) as usize]
            } else {
                [1u16, 2, 6, 7, 17, 18][rng.below(6) as usize]
            };
            // Image formats 5 and 19 need shared metrics from a fixed-size index.
            let image_fmt = if (image_fmt == 5 || image_fmt == 19) && !fixed {
                17
            } else {
                image_fmt
            };
            let glyphs: Vec<u16> = (start..=last).collect();
            let mut payloads: Vec<Option<Vec<u8>>> = Vec::new();
            for _ in &glyphs {
                if rng.chance(75) {
                    payloads.push(Some(embedded_glyph(rng, image_fmt, bit_depth)));
                } else {
                    payloads.push(None);
                }
            }
            let mut sub = Vec::new();
            let image_data_off = cbdt.len() as u32;
            let mut body = Vec::new();
            let image_size = payloads
                .iter()
                .flatten()
                .map(|p| p.len())
                .max()
                .unwrap_or(0)
                .max(1) as u32;
            match idx_fmt {
                1 => {
                    let mut offs = vec![0u32];
                    for p in &payloads {
                        let add = p.as_ref().map_or(0, |v| v.len()) as u32;
                        body.extend(p.clone().unwrap_or_default());
                        offs.push(offs.last().unwrap() + add);
                    }
                    put_u16(&mut sub, idx_fmt);
                    put_u16(&mut sub, image_fmt);
                    put_u32(&mut sub, image_data_off);
                    for o in offs {
                        put_u32(&mut sub, o);
                    }
                }
                3 => {
                    let mut offs = vec![0u16];
                    for p in &payloads {
                        let add = p.as_ref().map_or(0, |v| v.len()) as u16;
                        body.extend(p.clone().unwrap_or_default());
                        offs.push(offs.last().unwrap() + add);
                    }
                    put_u16(&mut sub, idx_fmt);
                    put_u16(&mut sub, image_fmt);
                    put_u32(&mut sub, image_data_off);
                    for o in offs {
                        put_u16(&mut sub, o);
                    }
                }
                2 => {
                    put_u16(&mut sub, idx_fmt);
                    put_u16(&mut sub, image_fmt);
                    put_u32(&mut sub, image_data_off);
                    put_u32(&mut sub, image_size);
                    let (h, w) = (rng.below(10) as u8, rng.below(10) as u8);
                    sub.extend_from_slice(&[h, w, 1, 2, 3, 4, 5, 6]);
                    for p in &payloads {
                        let mut v = p.clone().unwrap_or_default();
                        v.resize(image_size as usize, 0);
                        body.extend(v);
                    }
                }
                4 => {
                    let present: Vec<(u16, Vec<u8>)> = glyphs
                        .iter()
                        .zip(payloads.iter())
                        .filter_map(|(g, p)| p.clone().map(|v| (*g, v)))
                        .collect();
                    put_u16(&mut sub, idx_fmt);
                    put_u16(&mut sub, image_fmt);
                    put_u32(&mut sub, image_data_off);
                    put_u32(&mut sub, present.len() as u32);
                    let mut off = 0u32;
                    for (g, v) in &present {
                        put_u16(&mut sub, *g);
                        put_u16(&mut sub, off as u16);
                        body.extend(v.clone());
                        off += v.len() as u32;
                    }
                    put_u16(&mut sub, 0xFFFF);
                    put_u16(&mut sub, off as u16);
                }
                _ => {
                    // idx 5
                    let present: Vec<(u16, Vec<u8>)> = glyphs
                        .iter()
                        .zip(payloads.iter())
                        .filter_map(|(g, p)| p.clone().map(|v| (*g, v)))
                        .collect();
                    put_u16(&mut sub, idx_fmt);
                    put_u16(&mut sub, image_fmt);
                    put_u32(&mut sub, image_data_off);
                    put_u32(&mut sub, image_size);
                    let (h, w) = (rng.below(10) as u8, rng.below(10) as u8);
                    sub.extend_from_slice(&[h, w, 1, 2, 3, 4, 5, 6]);
                    put_u32(&mut sub, present.len() as u32);
                    for (g, _) in &present {
                        put_u16(&mut sub, *g);
                    }
                    for (_, v) in &present {
                        let mut v = v.clone();
                        v.resize(image_size as usize, 0);
                        body.extend(v);
                    }
                }
            }
            // The glyph bodies go to CBDT; the subtable keeps only its header and index.
            cbdt.extend_from_slice(&body);
            subtables.push(sub);
            records.push((start, last, 0));
            first_all = first_all.min(start);
            last_all = last_all.max(last);
            start = last + 1 + rng.below(3) as u16;
        }
        // Lay out index subtable array: records first, then subtable bodies.
        let mut array = Vec::new();
        let records_len = records.len() * 8;
        let mut sub_off = records_len;
        for (i, (f, l, _)) in records.iter().enumerate() {
            put_u16(&mut array, *f);
            put_u16(&mut array, *l);
            put_u32(&mut array, sub_off as u32);
            sub_off += subtables[i].len();
        }
        for s in &subtables {
            array.extend_from_slice(s);
        }
        let mut hdr = [0u8; 48];
        {
            let mut h = Vec::new();
            put_u32(&mut h, 0); // array offset patched later
            put_u32(&mut h, array.len() as u32);
            put_u32(&mut h, records.len() as u32);
            put_u32(&mut h, 0); // colorRef
            h.extend_from_slice(&[0; 24]); // hori + vert metrics
            put_u16(&mut h, if records.is_empty() { 0 } else { first_all });
            put_u16(&mut h, if records.is_empty() { 0 } else { last_all });
            h.extend_from_slice(&[ppem, ppem, bit_depth, flags]);
            hdr.copy_from_slice(&h);
        }
        strike_tables_len += array.len();
        strikes_bytes.push(array);
        strike_headers.push(hdr);
    }
    // CBLC: header, strike headers, then all index arrays.
    let mut cblc = Vec::new();
    put_u16(&mut cblc, major);
    put_u16(&mut cblc, 0);
    put_u32(&mut cblc, num_sizes);
    let arrays_start = 8 + 48 * num_sizes as usize;
    let _ = strike_tables_len;
    let mut pos = arrays_start;
    for (i, mut hdr) in strike_headers.into_iter().enumerate() {
        hdr[0..4].copy_from_slice(&(pos as u32).to_be_bytes());
        cblc.extend_from_slice(&hdr);
        pos += strikes_bytes[i].len();
    }
    for a in strikes_bytes {
        cblc.extend(a);
    }
    (cblc, cbdt)
}

fn gen_sbix(rng: &mut Rng, num_glyphs: u16) -> Vec<u8> {
    let n = 1 + rng.below(3) as u32;
    let mut out = Vec::new();
    put_u16(&mut out, 1);
    put_u16(&mut out, 1);
    put_u32(&mut out, n);
    let header_len = 8 + 4 * n as usize;
    let mut strikes = Vec::new();
    for _ in 0..n {
        let ppem = [16u16, 32, 64, 109, 160, 9, 200][rng.below(7) as usize];
        let mut s = Vec::new();
        put_u16(&mut s, ppem);
        put_u16(&mut s, 72);
        let offs_len = (num_glyphs as usize + 1) * 4;
        let mut entries: Vec<Vec<u8>> = Vec::new();
        for _ in 0..num_glyphs {
            if rng.chance(25) {
                entries.push(Vec::new());
                continue;
            }
            let mut e = Vec::new();
            put_i16(&mut e, rng.below(11) as i16 - 5);
            put_i16(&mut e, rng.below(11) as i16 - 5);
            let kind = rng.below(100);
            if kind < 80 {
                e.extend_from_slice(b"png ");
                let (w, h) = (rng.below(40) as u32, rng.below(40) as u32);
                e.extend(fake_png(rng, w, h));
            } else if kind < 90 {
                e.extend_from_slice(b"jpg ");
                e.extend(random_bytes(rng, 12));
            } else {
                e.extend_from_slice(b"dupe");
                put_u16(&mut e, rng.below(num_glyphs as u64) as u16);
            }
            entries.push(e);
        }
        let mut offs = Vec::new();
        let mut body = Vec::new();
        let mut cur = offs_len + 4;
        // Offsets are relative to the strike start, which begins with ppem and resolution.
        let base = 4 + offs_len;
        let _ = base;
        for e in &entries {
            offs.push(cur as u32);
            body.extend_from_slice(e);
            cur += e.len();
        }
        offs.push(cur as u32);
        for o in offs {
            put_u32(&mut s, o);
        }
        s.extend(body);
        strikes.push(s);
    }
    let mut pos = header_len;
    for s in &strikes {
        put_u32(&mut out, pos as u32);
        pos += s.len();
    }
    for s in strikes {
        out.extend(s);
    }
    out
}

fn gen_svg(rng: &mut Rng, num_glyphs: u16) -> Vec<u8> {
    let n = 1 + rng.below(3) as u16;
    let mut list = Vec::new();
    put_u16(&mut list, n);
    let mut docs = Vec::new();
    let list_index_len = 2 + 12 * n as usize;
    let mut start = 0u16;
    for _ in 0..n {
        let end = (start + rng.below(4) as u16).min(num_glyphs.saturating_sub(1));
        let mut d = if rng.chance(30) {
            vec![0x1F, 0x8B, 8, 0]
        } else {
            b"<svg/>".to_vec()
        };
        let extra = rng.below(10) as usize;
        d.extend(random_bytes(rng, extra));
        put_u16(&mut list, start);
        put_u16(&mut list, end);
        put_u32(&mut list, (list_index_len + docs.len()) as u32);
        put_u32(&mut list, d.len() as u32);
        docs.extend(d);
        start = end.saturating_add(1);
    }
    list.extend(docs);
    let mut out = Vec::new();
    put_u16(&mut out, 0);
    put_u32(&mut out, 10);
    put_u32(&mut out, 0);
    out.extend(list);
    out
}

fn table_dir(tables: &[(Tag, Vec<u8>)]) -> Vec<u8> {
    // Table records must be sorted by tag; the reader searches them by binary search.
    let mut tables: Vec<(Tag, Vec<u8>)> = tables.to_vec();
    tables.sort_by_key(|(t, _)| t.to_u32());
    let tables = &tables[..];
    let mut out = Vec::new();
    put_u32(&mut out, 0x0001_0000);
    put_u16(&mut out, tables.len() as u16);
    put_u16(&mut out, 0);
    put_u16(&mut out, 0);
    put_u16(&mut out, 0);
    let mut offset = 12 + 16 * tables.len();
    let mut body = Vec::new();
    for (tag, data) in tables {
        out.extend_from_slice(&tag.to_u32().to_be_bytes());
        put_u32(&mut out, 0);
        put_u32(&mut out, offset as u32);
        put_u32(&mut out, data.len() as u32);
        body.extend_from_slice(data);
        let pad = (4 - data.len() % 4) % 4;
        body.extend(std::iter::repeat_n(0u8, pad));
        offset += data.len() + pad;
    }
    out.extend(body);
    out
}

fn gen_font(rng: &mut Rng) -> (Vec<u8>, bool) {
    let num_glyphs = 4 + rng.below(40) as u16;
    let long_loca = rng.chance(50);
    let mut glyf = Vec::new();
    let mut loca_offsets = vec![0u32];
    for _ in 0..num_glyphs {
        if rng.chance(20) {
            // empty glyph
        } else {
            put_i16(&mut glyf, 0);
            put_i16(&mut glyf, 0);
            put_i16(&mut glyf, rng.below(300) as i16 - 60);
            put_i16(&mut glyf, 0);
            put_i16(&mut glyf, 0);
            put_u16(&mut glyf, 0);
        }
        loca_offsets.push(glyf.len() as u32);
    }
    let mut loca = Vec::new();
    for o in &loca_offsets {
        if long_loca {
            put_u32(&mut loca, *o);
        } else {
            put_u16(&mut loca, (*o / 2) as u16);
        }
    }
    let mut head = vec![0u8; 54];
    head[0..4].copy_from_slice(&0x0001_0000u32.to_be_bytes());
    head[50..52].copy_from_slice(&(if long_loca { 1i16 } else { 0i16 }).to_be_bytes());
    head[18..20].copy_from_slice(&1000u16.to_be_bytes());
    let mut hhea = vec![0u8; 36];
    hhea[34..36].copy_from_slice(&num_glyphs.to_be_bytes());
    let mut hmtx = Vec::new();
    for _ in 0..num_glyphs {
        put_u16(&mut hmtx, rng.below(1500) as u16);
        put_i16(&mut hmtx, rng.below(200) as i16 - 50);
    }
    let mut maxp = vec![0u8; 32];
    maxp[0..4].copy_from_slice(&0x0001_0000u32.to_be_bytes());
    maxp[4..6].copy_from_slice(&num_glyphs.to_be_bytes());
    let mut tables: Vec<(Tag, Vec<u8>)> = vec![
        (Tag::new(*b"head"), head),
        (Tag::new(*b"hhea"), hhea),
        (Tag::new(*b"maxp"), maxp),
        (Tag::new(*b"hmtx"), hmtx),
        (Tag::new(*b"loca"), loca),
        (Tag::new(*b"glyf"), glyf),
    ];
    if rng.chance(60) {
        tables.push((Tag::new(*b"sbix"), gen_sbix(rng, num_glyphs)));
    }
    if rng.chance(60) {
        let (cblc, cbdt) = gen_bitmap_pair(rng, num_glyphs, 3);
        tables.push((Tag::new(*b"CBLC"), cblc));
        tables.push((Tag::new(*b"CBDT"), cbdt));
    }
    if rng.chance(30) {
        let (eblc, ebdt) = gen_bitmap_pair(rng, num_glyphs, 2);
        tables.push((Tag::new(*b"EBLC"), eblc));
        tables.push((Tag::new(*b"EBDT"), ebdt));
    }
    if rng.chance(20) {
        tables.push((Tag::new(*b"SVG "), gen_svg(rng, num_glyphs)));
    }
    let mut font = table_dir(&tables);
    // Corrupt a fifth of the fonts so that error paths are exercised too.
    let corrupt = rng.chance(20);
    if corrupt {
        let cut = font.len() - 1 - rng.below((font.len() / 3) as u64) as usize;
        font.truncate(cut);
    }
    (font, corrupt)
}

fn fp(d: &[u8]) -> u64 {
    let mut h: u64 = 7;
    for &b in d {
        h = (h * 131 + b as u64) % 1_000_000_007;
    }
    h
}

fn fmt_fmt(f: BitmapDataFormat) -> u8 {
    match f {
        BitmapDataFormat::ByteAligned => 0,
        BitmapDataFormat::BitAligned => 1,
        BitmapDataFormat::Png => 2,
    }
}

fn describe_selected(s: &SelectedBitmap) -> String {
    let (kind, bytes, mask) = match s.data {
        BitmapData::Bgra(d) => (0, d, "-".to_string()),
        BitmapData::Png(d) => (1, d, "-".to_string()),
        BitmapData::Mask(m) => (2, m.data, format!("{}/{}", m.bpp, u8::from(m.is_packed))),
    };
    let origin = match s.placement_origin {
        BitmapOrigin::TopLeft => 0,
        BitmapOrigin::BottomLeft => 1,
    };
    let adv = match s.advance {
        Some(a) => format!("{}", a as i64),
        None => "-".to_string(),
    };
    format!(
        "S kind={kind} len={} fp={} mask={mask} bear={},{} inner={},{} ppem={},{} adv={adv} w={} h={} origin={origin}",
        bytes.len(),
        fp(bytes),
        s.bearing_x as i64,
        s.bearing_y as i64,
        s.inner_bearing_x as i64,
        s.inner_bearing_y as i64,
        s.ppem_x as i64,
        s.ppem_y as i64,
        s.width,
        s.height,
    )
}

fn describe_glyph(g: &BitmapGlyph) -> String {
    let m = g.metrics;
    let v = match g.vert_metrics {
        Some(v) => format!(
            "{},{},{},{},{}",
            v.height, v.width, v.bearing_x, v.bearing_y, v.advance
        ),
        None => "none".to_string(),
    };
    format!(
        "G fmt={} img={} bd={} m={},{},{},{},{} v={v} len={} fp={}",
        fmt_fmt(g.format),
        g.image_format,
        g.bit_depth,
        m.height,
        m.width,
        m.bearing_x,
        m.bearing_y,
        m.advance,
        g.data.len(),
        fp(g.data),
    )
}

fn describe_sbix(g: &rune_font::SbixGlyph) -> String {
    format!(
        "SG ox={} oy={} type={} len={} fp={}",
        g.origin_offset_x,
        g.origin_offset_y,
        g.graphic_type.to_u32(),
        g.data.len(),
        fp(g.data)
    )
}

fn describe_sbix_strike(s: &SbixStrike) -> String {
    format!("ST ppem={} res={}", s.ppem(), s.resolution())
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let dir = std::path::PathBuf::from(&args[1]);
    let emoji = std::fs::read(&args[2]).expect("emoji font");
    let mut rng = Rng(0x5eed_51);
    let mut cases = String::new();
    let mut out = String::new();
    let mut fonts: Vec<(String, Vec<u8>)> = vec![("emoji".to_string(), emoji)];
    for i in 0..40 {
        let (bytes, _) = gen_font(&mut rng);
        let name = format!("f{i}");
        std::fs::write(dir.join(format!("{name}.bin")), &bytes).unwrap();
        fonts.push((name, bytes));
    }
    let kinds = [("sbix", 0u8), ("cbdt", 1), ("ebdt", 2)];
    let ppems: [Option<f32>; 6] = [None, Some(8.0), Some(16.0), Some(32.0), Some(17.0), Some(109.0)];
    for (name, bytes) in &fonts {
        let is_emoji = name == "emoji";
        let font = match FontRef::from_data(bytes) {
            Ok(f) => f,
            Err(e) => {
                let _ = writeln!(out, "F {name} {e}");
                let _ = writeln!(cases, "F {name}");
                continue;
            }
        };
        let num_glyphs = font.maxp().map(|m| m.num_glyphs).unwrap_or(0);
        let gids: Vec<u16> = if is_emoji {
            vec![1, 2, 5, 9, 12, 60, 100]
        } else {
            (0..=num_glyphs + 1).collect()
        };
        let ppem_list: &[Option<f32>] = if is_emoji { &ppems[..4] } else { &ppems };
        for (_, k) in kinds {
            for &p in ppem_list {
                for &g in &gids {
                    let pv = match p {
                        Some(v) => format!("{v}"),
                        None => "-".to_string(),
                    };
                    let line = format!("sel {name} {k} {pv} {g}");
                    let _ = writeln!(cases, "{line}");
                    let kind = match k {
                        0 => BitmapFormat::Sbix,
                        1 => BitmapFormat::Cbdt,
                        _ => BitmapFormat::Ebdt,
                    };
                    let res = select_bitmap_glyph(&font, kind, p, GlyphId(g));
                    let text = match res {
                        Some(s) => describe_selected(&s),
                        None => "N".to_string(),
                    };
                    let _ = writeln!(out, "{text}");
                }
            }
        }
        if is_emoji {
            continue;
        }
        if let Ok(Some(sbix)) = font.sbix() {
            for i in 0..sbix.strike_count() + 1 {
                let _ = writeln!(cases, "sbixs {name} {i}");
                match sbix.strike(i) {
                    Ok(Some(s)) => {
                        let _ = writeln!(out, "{}", describe_sbix_strike(&s));
                        for g in 0..=num_glyphs + 1 {
                            let _ = writeln!(cases, "sbixg {name} {i} {g}");
                            match s.glyph(GlyphId(g)) {
                                Ok(Some(gl)) => {
                                    let _ = writeln!(out, "{}", describe_sbix(&gl));
                                }
                                Ok(None) => {
                                    let _ = writeln!(out, "N");
                                }
                                Err(e) => {
                                    let _ = writeln!(out, "E {e}");
                                }
                            }
                        }
                    }
                    Ok(None) => {
                        let _ = writeln!(out, "N");
                    }
                    Err(e) => {
                        let _ = writeln!(out, "E {e}");
                    }
                }
            }
            for g in 0..=num_glyphs + 1 {
                let _ = writeln!(cases, "sbixhas {name} {g}");
                let _ = writeln!(out, "{}", sbix.has_non_png_glyph(g) as u8);
            }
            for p in [0u16, 8, 16, 32, 100, 200, 300] {
                let _ = writeln!(cases, "sbixbest {name} {p}");
                match sbix.best_strike(p) {
                    Some(s) => {
                        let _ = writeln!(out, "BS ppem={} res={}", s.ppem(), s.resolution());
                    }
                    None => {
                        let _ = writeln!(out, "N");
                    }
                }
            }
        }
        for loc in ["C", "E"] {
            let table = if loc == "C" {
                font.color_bitmaps()
            } else {
                font.embedded_bitmaps()
            };
            match table {
                Ok(Some(t)) => {
                    for i in 0..t.strike_count() + 1 {
                        let _ = writeln!(cases, "bms {name} {loc} {i}");
                        match t.strike(i) {
                            Ok(Some(s)) => {
                                let _ = writeln!(
                                    out,
                                    "BT ppemx={} ppemy={} bd={} flags={} start={} end={}",
                                    s.ppem_x(),
                                    s.ppem_y(),
                                    s.bit_depth(),
                                    s.flags(),
                                    s.start_glyph_id().0,
                                    s.end_glyph_id().0
                                );
                                for g in 0..=num_glyphs + 1 {
                                    let _ = writeln!(cases, "bmg {name} {loc} {i} {g}");
                                    match s.glyph(GlyphId(g)) {
                                        Ok(Some(gl)) => {
                                            let _ = writeln!(out, "{}", describe_glyph(&gl));
                                        }
                                        Ok(None) => {
                                            let _ = writeln!(out, "N");
                                        }
                                        Err(e) => {
                                            let _ = writeln!(out, "E {e}");
                                        }
                                    }
                                }
                            }
                            Ok(None) => {
                                let _ = writeln!(out, "N");
                            }
                            Err(e) => {
                                let _ = writeln!(out, "E {e}");
                            }
                        }
                    }
                    for p in [0u16, 8, 16, 17, 32, 48, 109, 200, 255] {
                        let _ = writeln!(cases, "bmbest {name} {loc} {p}");
                        match t.best_strike(p) {
                            Some(s) => {
                                let _ = writeln!(
                                    out,
                                    "BB ppemx={} ppemy={} bd={}",
                                    s.ppem_x(),
                                    s.ppem_y(),
                                    s.bit_depth()
                                );
                            }
                            None => {
                                let _ = writeln!(out, "N");
                            }
                        }
                    }
                }
                Ok(None) => {
                    let _ = writeln!(cases, "bmnone {name} {loc}");
                    let _ = writeln!(out, "N");
                }
                Err(e) => {
                    let _ = writeln!(cases, "bmnone {name} {loc}");
                    let _ = writeln!(out, "E {e}");
                }
            }
        }
        if let Some(svg_bytes) = font.table_data(Tag::new(*b"SVG ")).map(|s| s.to_vec()) {
            match Svg::parse(&svg_bytes) {
                Ok(svg) => {
                    let _ = writeln!(cases, "svgcount {name}");
                    let _ = writeln!(out, "SV n={}", svg.document_count());
                    for i in 0..svg.document_count() + 1 {
                        let _ = writeln!(cases, "svgdoc {name} {i}");
                        match svg.document(i) {
                            Some(d) => {
                                let _ = writeln!(
                                    out,
                                    "SD start={} end={} len={} fp={} gz={}",
                                    d.start_glyph_id.0,
                                    d.end_glyph_id.0,
                                    d.data.len(),
                                    fp(d.data),
                                    u8::from(d.is_gzip)
                                );
                            }
                            None => {
                                let _ = writeln!(out, "N");
                            }
                        }
                    }
                    for g in 0..=num_glyphs + 1 {
                        let _ = writeln!(cases, "svgglyph {name} {g}");
                        match svg.glyph(GlyphId(g)) {
                            Some(d) => {
                                let _ = writeln!(
                                    out,
                                    "SGL start={} end={} len={} fp={}",
                                    d.start_glyph_id.0,
                                    d.end_glyph_id.0,
                                    d.data.len(),
                                    fp(d.data)
                                );
                            }
                            None => {
                                let _ = writeln!(out, "N");
                            }
                        }
                    }
                }
                Err(e) => {
                    let _ = writeln!(cases, "svgcount {name}");
                    let _ = writeln!(out, "E {e}");
                }
            }
        }
    }
    std::fs::write(dir.join("cases.txt"), &cases).unwrap();
    std::io::stdout().write_all(out.as_bytes()).unwrap();
}
