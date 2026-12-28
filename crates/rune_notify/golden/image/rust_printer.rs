// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/image.rs (golden printer)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
//
// Golden printer: prints the public and crate-level API of image.rs over deterministic generated
// inputs. The Mojo driver (golden/image/golden.mojo) prints the same lines; the outputs must be
// identical. Build and run (no cargo project needed):
//   rustc -O --cfg test --edition 2024 crates/rune_notify/golden/image/rust_printer.rs -o <dir>/printer
//   <dir>/printer > rust.txt
#![allow(dead_code, unused)]

#[path = "../../../../upstream/src/crates/rune-notify/src/image.rs"]
mod image;

use image::*;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::Duration;

struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        self.0 >> 33
    }
    fn rnd(&mut self, n: u64) -> u64 {
        self.next() % n
    }
    // 62 random bits from two draws.
    fn rnd62(&mut self, n: u64) -> u64 {
        let v = (self.next() << 31) | self.next();
        v % n
    }
    fn rbytes(&mut self, len: usize) -> Vec<u8> {
        (0..len).map(|_| (self.next() & 0xFF) as u8).collect()
    }
}

fn fnv(b: &[u8]) -> u64 {
    let mut h: u64 = 0xcbf29ce484222325;
    for &x in b {
        h ^= x as u64;
        h = h.wrapping_mul(0x100000001b3);
    }
    h
}

fn fmt_name(f: Option<ImageFormat>) -> String {
    match f {
        None => "None".to_string(),
        Some(f) => f.extension().to_string(),
    }
}

fn dims(d: Option<(u32, u32)>) -> String {
    match d {
        None => "None".to_string(),
        Some((w, h)) => format!("{},{}", w, h),
    }
}

fn be16(v: &mut Vec<u8>, x: u16) {
    v.extend_from_slice(&x.to_be_bytes());
}
fn be32(v: &mut Vec<u8>, x: u32) {
    v.extend_from_slice(&x.to_be_bytes());
}
fn le16(v: &mut Vec<u8>, x: u16) {
    v.extend_from_slice(&x.to_le_bytes());
}

const MIMES: [&str; 11] = [
    "image/png", " IMAGE/PNG ", "image/jpg", "Image/JPEG", "image/jpeg\t", "image/gif",
    "image/webp", "image/bmp", "", "image/pn", "image/png;",
];
const MIMES2: [&str; 6] = ["image/png", "image/jpeg", "image/gif", "image/webp", "IMAGE/GIF", "image/bmp"];
const EXTS: [&str; 11] = ["png", "PNG", "jpg", "JPEG", "jpeg", "Gif", "webp", "bmp", "", "p ng", "pn"];
const PREFIX: [&str; 9] = ["/", "//", "C:\\", "c:/", "", "/x/", "\\\\srv\\", "http://h/", "D:"];
const SEGS: [&str; 8] = ["dir", "..", ".", "a b", "a:b", "x\u{1}y", "e", ""];
const FILES: [&str; 13] = [
    "a.png", "B.JPG", "c.webp", "d.bmp", "e", ".png", "f.jpeg", "g.gif", "h.png:s", "i.PnG", "j.",
    "k.jpg.bak", "tab\tname.png",
];

fn gen_path(r: &mut Rng) -> String {
    let mut s = PREFIX[r.rnd(9) as usize].to_string();
    let nseg = r.rnd(4) as usize;
    let sep = if r.rnd(2) == 0 { "/" } else { "\\" };
    for _ in 0..nseg {
        s.push_str(SEGS[r.rnd(8) as usize]);
        s.push_str(sep);
    }
    s.push_str(FILES[r.rnd(13) as usize]);
    s
}

fn gen_bytes(r: &mut Rng, kind: u64) -> Vec<u8> {
    match kind {
        0 => {
            let len = r.rnd(64) as usize;
            r.rbytes(len)
        }
        1 => {
            let mut v = vec![0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A];
            let ihdr_len = if r.rnd(4) == 0 { r.rnd(20) as u32 } else { 13 };
            be32(&mut v, ihdr_len);
            v.extend_from_slice(b"IHDR");
            be32(&mut v, r.rnd(4200) as u32);
            be32(&mut v, r.rnd(4200) as u32);
            let pad = r.rnd(6) as usize;
            v.extend(r.rbytes(pad));
            if r.rnd(5) == 0 {
                let cut = r.rnd(v.len() as u64 + 1) as usize;
                v.truncate(cut);
            }
            v
        }
        2 => {
            let tags: [&[u8]; 3] = [b"GIF89a", b"GIF87a", b"GIF89b"];
            let mut v = tags[r.rnd(3) as usize].to_vec();
            le16(&mut v, r.rnd(65536) as u16);
            le16(&mut v, r.rnd(65536) as u16);
            let pad = r.rnd(4) as usize;
            v.extend(r.rbytes(pad));
            if r.rnd(5) == 0 {
                let cut = r.rnd(v.len() as u64 + 1) as usize;
                v.truncate(cut);
            }
            v
        }
        3 => {
            let markers: [u8; 15] = [
                0xE0, 0xDB, 0xC4, 0xC0, 0xC1, 0xC2, 0xC5, 0xC9, 0xCD, 0xFF, 0x00, 0x01, 0xD0, 0xD9, 0xDA,
            ];
            let mut v = vec![0xFF, 0xD8];
            let nseg = r.rnd(5) + 1;
            for _ in 0..nseg {
                if r.rnd(6) == 0 {
                    v.push(0xFF);
                }
                v.push(0xFF);
                v.push(markers[r.rnd(15) as usize]);
                let seg_len = r.rnd(12) as usize;
                be16(&mut v, seg_len as u16);
                let payload_len = if seg_len >= 2 { seg_len - 2 } else { r.rnd(2) as usize };
                v.extend(r.rbytes(payload_len));
            }
            v
        }
        _ => {
            let tags: [&[u8]; 4] = [b"VP8X", b"VP8L", b"VP8 ", b"VP8Q"];
            let tag_i = r.rnd(4) as usize;
            let mut v = b"RIFF".to_vec();
            v.extend(r.rbytes(4));
            v.extend_from_slice(b"WEBP");
            v.extend_from_slice(tags[tag_i]);
            let body = 30 + r.rnd(40) as usize;
            v.extend(r.rbytes(body));
            if tag_i == 1 && r.rnd(2) == 0 {
                v[20] = 0x2F;
            }
            if tag_i == 2 && r.rnd(2) == 0 {
                v[20] &= !1;
                v[23] = 0x9d;
                v[24] = 0x01;
                v[25] = 0x2a;
            }
            v
        }
    }
}

fn gen_dur(r: &mut Rng) -> Option<Duration> {
    match r.rnd(7) {
        0 => None,
        1 => Some(Duration::ZERO),
        2 => Some(Duration::new(r.rnd(3), r.rnd(1_000_000_000) as u32)),
        3 => Some(Duration::new(r.rnd(1_000_000), r.rnd(1_000_000_000) as u32)),
        4 => Some(Duration::new(r.rnd62(1_000_000_000_000), r.rnd(1_000_000_000) as u32)),
        5 => Some(Duration::new(0, r.rnd(1_000_000) as u32)),
        _ => Some(Duration::new(r.rnd(12_000_000_000), r.rnd(1_000_000_000) as u32)),
    }
}

fn resolved_str(r: Option<(ImageFormat, Vec<u8>)>) -> String {
    match r {
        None => "None".to_string(),
        Some((f, b)) => format!("{},{},{:016x}", f.extension(), b.len(), fnv(&b)),
    }
}

fn main() {
    let mut r = Rng(0x2545F4914F6CDD1D);

    // A: MIME parsing.
    for i in 0..1000 {
        let m = MIMES[r.rnd(MIMES.len() as u64) as usize];
        println!("A {} [{}] {}", i, m, fmt_name(ImageFormat::from_mime(m)));
    }
    // B: extension parsing.
    for i in 0..1000 {
        let e = EXTS[r.rnd(EXTS.len() as u64) as usize];
        println!("B {} [{}] {}", i, e, fmt_name(ImageFormat::from_extension(e)));
    }
    // C: local path validation.
    for i in 0..3000 {
        let p = gen_path(&mut r);
        println!("C {} [{}] {}", i, p, fmt_name(validate_local_path(Path::new(&p))));
    }
    // D: encoded validation.
    for i in 0..1000 {
        let mime = MIMES2[r.rnd(6) as usize];
        let kind = r.rnd(5);
        let mut bytes = gen_bytes(&mut r, kind);
        if r.rnd(10) == 0 {
            bytes.clear();
        }
        println!("D {} [{}] {} {}", i, mime, bytes.len(), fmt_name(validate_encoded(mime, &bytes)));
    }
    // E: header probes and dimension validation.
    for i in 0..1500 {
        let kind = r.rnd(5);
        let rf = r.rnd(4) as usize;
        let f = match kind {
            1 => ImageFormat::Png,
            2 => ImageFormat::Gif,
            3 => ImageFormat::Jpeg,
            4 => ImageFormat::Webp,
            _ => [ImageFormat::Png, ImageFormat::Jpeg, ImageFormat::Gif, ImageFormat::Webp][rf],
        };
        let bytes = gen_bytes(&mut r, kind);
        println!(
            "E {} {} {} probe={} valid={}",
            i,
            f.extension(),
            kind,
            dims(probe_encoded_dimensions(f, &bytes)),
            dims(validate_encoded_dimensions(f, &bytes))
        );
    }
    // F: RGBA dimension and length validation.
    for i in 0..1000 {
        let pick = |r: &mut Rng| -> u32 {
            match r.rnd(8) {
                0 => 0,
                1 => 1,
                2 => 2,
                3 => 3,
                4 => 4095,
                5 => 4096,
                6 => 4097,
                _ => r.rnd(5000) as u32,
            }
        };
        let w = pick(&mut r);
        let h = pick(&mut r);
        let expected = w as u64 * h as u64 * 4;
        let len: u64 = match r.rnd(4) {
            0 => expected,
            1 => expected + 1,
            2 => 0,
            _ => expected.saturating_sub(1),
        };
        let len = if len > 2_000_000 { 3 } else { len };
        let px = vec![0u8; len as usize];
        let got = validate_rgba(w, h, &px);
        let exp_s = match got {
            None => "None".to_string(),
            Some(n) => n.to_string(),
        };
        println!("F {} {} {} {} -> {}", i, w, h, len, exp_s);
    }
    // G: file URIs.
    for i in 0..1500 {
        let p = gen_path(&mut r);
        let got = path_to_file_uri(Path::new(&p));
        let s = match got {
            None => "None".to_string(),
            Some(u) => u,
        };
        println!("G {} [{}] {}", i, p, s);
    }
    // H: checksums.
    for i in 0..600 {
        let len = r.rnd(300) as usize;
        let data = r.rbytes(len);
        let split = r.rnd(len as u64 + 1) as usize;
        let c = crc32(&[&data[..split], &data[split..]]);
        println!("H {} {} {:08x} {:08x}", i, len, c, adler32(&data));
    }
    // I: RGBA to PNG encoding.
    let mut dims_pool: Vec<(u32, u32)> = Vec::new();
    for i in 0..400 {
        let (w, h) = if r.rnd(20) == 0 {
            (0u32, 5u32)
        } else {
            (1 + r.rnd(24) as u32, 1 + r.rnd(24) as u32)
        };
        let px = r.rbytes(w as usize * h as usize * 4);
        let out = encode_rgba_as_png(w, h, &px);
        println!("I {} {} {} {}", i, w, h, resolved_str(out.map(|b| (ImageFormat::Png, b))));
        dims_pool.push((w, h));
    }
    for (i, (w, h)) in [(128u32, 128u32), (200, 100), (1, 4096), (300, 60)].iter().enumerate() {
        let px = r.rbytes(*w as usize * *h as usize * 4);
        let out = encode_rgba_as_png(*w, *h, &px);
        println!("I big {} {} {} {}", i, w, h, resolved_str(out.map(|b| (ImageFormat::Png, b))));
    }
    // J: in-memory resolution.
    for i in 0..800 {
        let pick = r.rnd(3);
        let img = match pick {
            0 => NotificationImage::path("x.png"),
            1 => {
                let mime = MIMES2[r.rnd(6) as usize];
                let kind = r.rnd(5);
                NotificationImage::encoded(mime, gen_bytes(&mut r, kind))
            }
            _ => {
                let (w, h) = dims_pool[r.rnd(dims_pool.len() as u64) as usize];
                let px = r.rbytes(w as usize * h as usize * 4);
                NotificationImage::rgba(w, h, px)
            }
        };
        println!("J {} {}", i, resolved_str(resolve_in_memory_encoded(&img)));
    }
    // K: expiry clamps.
    for i in 0..1500 {
        let ttl = gen_dur(&mut r);
        let now = r.rnd62(2_000_000_000_000_000) as i64 - 1_000_000_000_000_000;
        let s32 = match expiry_millis_i32(ttl) { None => "None".into(), Some(v) => v.to_string() };
        let s64 = match expiry_millis_i64(ttl) { None => "None".into(), Some(v) => v.to_string() };
        let su = match expiry_millis_u32(ttl) { None => "None".into(), Some(v) => v.to_string() };
        let sn = match expiry_nanos_i64(ttl) { None => "None".into(), Some(v) => v.to_string() };
        let st = match expiration_universal_time(now, ttl) { None => "None".into(), Some(v) => v.to_string() };
        println!("K {} {} {} {} {} {}", i, s32, s64, su, sn, st);
    }
    // L: expiry tracker sequences (threshold 4).
    let ids = ["a", "b", "c", "d", "e", "f"];
    for seq_i in 0..40 {
        let mut t = ExpiryTracker::new(4);
        let mut now: u64 = 1000;
        let mut last_seq: u64 = 0;
        for op in 0..60 {
            now += r.rnd(50);
            let id = ids[r.rnd(6) as usize];
            match r.rnd(10) {
                0..=5 => {
                    let ms = if r.rnd(3) == 0 { 0 } else { r.rnd(300) };
                    let (seq, expired) = t.arm_at(id, now, Duration::from_millis(ms));
                    last_seq = seq;
                    println!(
                        "L {} {} arm {} ms={} seq={} expired=[{}] len={}",
                        seq_i, op, id, ms, seq, expired.join(","), t.len()
                    );
                }
                6 | 7 => {
                    t.cancel(id);
                    println!("L {} {} cancel {} len={}", seq_i, op, id, t.len());
                }
                _ => {
                    let s = if r.rnd(2) == 0 { last_seq } else { r.rnd(10) };
                    let ok = t.complete(id, s);
                    println!("L {} {} complete {} {} -> {} len={}", seq_i, op, id, s, ok, t.len());
                }
            }
        }
    }
    // M: file-backed resolution in a fixture directory shared with the Mojo driver.
    let tmp = std::env::temp_dir();
    let fix: PathBuf = tmp.join("rune_notify_golden_image_fixtures");
    fs::create_dir_all(&fix).unwrap();
    let f1 = fix.join("f1.png");
    let png = encode_rgba_as_png(2, 3, &(0..24).map(|x| (x * 7) as u8).collect::<Vec<u8>>()).unwrap();
    fs::write(&f1, &png).unwrap();
    fs::write(fix.join("empty.png"), b"").unwrap();
    fs::write(fix.join("junk.png"), (0..100).map(|x| (x * 13) as u8).collect::<Vec<u8>>()).unwrap();
    let f1s = f1.to_str().unwrap().to_string();
    let rel = "f1.png".to_string();
    let missing = fix.join("missing.png").to_str().unwrap().to_string();
    let empty = fix.join("empty.png").to_str().unwrap().to_string();
    let junk = fix.join("junk.png").to_str().unwrap().to_string();
    let rv = |p: &str| resolved_str(read_validated_bytes(&NotificationImage::path(p)));
    println!("M1 {}", rv(&f1s));
    println!("M2 {}", match resolve_local_file_path(&NotificationImage::path(f1s.clone())) { None => "None".to_string(), Some(p) => format!("Some({})", p.to_str().unwrap()) });
    println!("M3 {}", rv(&rel));
    println!("M4 {}", rv(&missing));
    println!("M5 {}", rv(&empty));
    println!("M6 {}", rv(&junk));
    println!("M7 {}", match resolve_local_file_path(&NotificationImage::path(rel.clone())) { None => "None".to_string(), Some(p) => format!("Some({})", p.display()) });
    let mut tracked_ok = 0;
    let mut tmp_sample: Vec<PathBuf> = Vec::new();
    let mut st_probe = None;
    for i in 0..70 {
        let px: Vec<u8> = (0..16).map(|x| (x + i) as u8).collect();
        let p = resolve_local_file_path(&NotificationImage::rgba(2, 2, px.clone()));
        let p = p.expect("materialize");
        if i == 0 { st_probe = Some(p.clone()); }
        tmp_sample.push(p);
    }
    for p in &tmp_sample {
        if p.exists() { tracked_ok += 1; }
    }
    println!("M8 live={} first_exists={}", tracked_ok, st_probe.map(|p| p.exists()).unwrap_or(false));
    let last = &tmp_sample[69];
    println!("M9 {}", resolved_str(Some((ImageFormat::Png, fs::read(last).unwrap()))));
}
