#![allow(dead_code, unused_imports)]
// Golden driver for part 73.6 (from_url/bitmap header probe, from_url/path). run.sh extracts the native
// parts of upstream bitmap.rs (everything before the wasm-only WebBitmap) and path.rs into GOLDEN_FROM_URL_DIR.
// It prints the same text as golden/from_url_bitmap/golden_from_url_bitmap.mojo.
// Header lines: "h i len sum verdict". URL lines: "u i OK path" or "u i ERR".

#[derive(Debug)]
pub struct ImageError(pub String);

mod bitmap {
    include!(concat!(env!("GOLDEN_FROM_URL_DIR"), "/bitmap_part.rs"));
}

mod path {
    include!(concat!(env!("GOLDEN_FROM_URL_DIR"), "/path_part.rs"));
}

use bitmap::header_proven_opaque;
use path::file_path;

const PNG_SIG: [u8; 8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

const FRAGS: [&str; 38] = [
    "file://", "file:///", "file://localhost/", "FILE:", "file:", "http://", "a:", "C:", "/", "\\", "//",
    "\\\\", "?", "..", "%2F", "%41", "%zz", "%", "tmp", "dir", "CON", "nul.txt", "com1", "LPT9.x", "%FF",
    "%C3%A9", "localhost", ".", " ", "x+y", "1x:", "-", "%5C", "%2e", "a.b.c", "PRN.", "aux", "%E4",
];

struct Lcg(u64);

impl Lcg {
    fn next(&mut self, m: u64) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        (self.0 >> 8) % m
    }
}

fn rb(r: &mut Lcg, n: u64) -> Vec<u8> {
    let mut out = Vec::new();
    for _ in 0..n {
        out.push(r.next(256) as u8);
    }
    out
}

fn push_chunk(v: &mut Vec<u8>, kind: &[u8; 4], data: &[u8]) {
    v.extend((data.len() as u32).to_be_bytes());
    v.extend(kind);
    v.extend(data);
    v.extend([0u8, 0, 0, 0]);
}

fn push_riff(body: &mut Vec<u8>, tag: &[u8; 4], p: &[u8]) {
    body.extend(tag);
    body.extend((p.len() as u32).to_le_bytes());
    body.extend(p);
    if p.len() & 1 == 1 {
        body.push(0);
    }
}

fn png_fixed() -> Vec<u8> {
    let mut v = PNG_SIG.to_vec();
    let mut ihdr = vec![0u8; 13];
    ihdr[3] = 1;
    ihdr[7] = 1;
    ihdr[8] = 8;
    ihdr[9] = 2;
    push_chunk(&mut v, b"IHDR", &ihdr);
    push_chunk(&mut v, b"IDAT", &[0]);
    push_chunk(&mut v, b"IEND", &[]);
    v
}

fn gen_header(r: &mut Lcg) -> Vec<u8> {
    let k = r.next(8);
    match k {
        0 => {
            let n = r.next(64);
            rb(r, n)
        }
        1 => {
            let n = r.next(20);
            let mut v = vec![0xFFu8, 0xD8];
            let extra = rb(r, n);
            v.extend(extra);
            v
        }
        2 => {
            let ct: u8 = [0u8, 2, 3, 1, 4, 5, 6, 7][r.next(8) as usize];
            let mut v = PNG_SIG.to_vec();
            let ihdr_len: usize = if r.next(5) == 0 { 12 } else { 13 };
            let mut ihdr = vec![0u8; ihdr_len];
            if ihdr_len == 13 {
                ihdr[3] = 1;
                ihdr[7] = 1;
                ihdr[8] = 8;
                ihdr[9] = ct;
            }
            push_chunk(&mut v, b"IHDR", &ihdr);
            let m = r.next(5);
            for _ in 0..m {
                let kinds: [&[u8; 4]; 7] = [b"tEXt", b"gAMA", b"PLTE", b"tRNS", b"IDAT", b"IHDR", b"zTXt"];
                let kd = kinds[r.next(7) as usize];
                let dl = r.next(4);
                let data = rb(r, dl);
                push_chunk(&mut v, kd, &data);
            }
            if r.next(4) != 0 {
                push_chunk(&mut v, b"IDAT", &[0]);
            }
            if r.next(4) != 0 {
                push_chunk(&mut v, b"IEND", &[]);
            }
            if r.next(6) == 0 {
                let cut = r.next(v.len() as u64) as usize;
                v.truncate(cut);
            }
            v
        }
        3 => {
            let mut body = b"WEBP".to_vec();
            let m = 1 + r.next(3);
            for _ in 0..m {
                let tags: [&[u8; 4]; 7] = [b"VP8 ", b"VP8X", b"VP8L", b"ALPH", b"EXIF", b"ANIM", b"ANMF"];
                let tag: &[u8; 4] = tags[r.next(7) as usize];
                let payload: Vec<u8> = if tag == b"VP8 " {
                    let mut p: Vec<u8> = vec![0, 0, 0, 0x9D, 1, 0x2A, 0x10, 0, 0x10, 0];
                    if r.next(4) == 0 {
                        p[0] = 1;
                    }
                    if r.next(5) == 0 {
                        let b = r.next(256) as u8;
                        p.push(b);
                    }
                    p
                } else if tag == b"VP8X" {
                    let flags: u8 = [0x00u8, 0x20, 0x10, 0x02, 0x2C][r.next(5) as usize];
                    let l: usize = if r.next(8) == 0 { 9 } else { 10 };
                    let mut p = vec![0u8; l];
                    p[0] = flags;
                    p
                } else if tag == b"VP8L" {
                    let mut p: Vec<u8> = vec![0x2F];
                    for _ in 0..4 {
                        let b = r.next(256) as u8;
                        p.push(b);
                    }
                    p
                } else if tag == b"ALPH" {
                    let b = r.next(256) as u8;
                    vec![b]
                } else if tag == b"EXIF" {
                    let n = r.next(4);
                    rb(r, n)
                } else if tag == b"ANIM" {
                    vec![0u8; 6]
                } else {
                    vec![0u8; 16]
                };
                push_riff(&mut body, tag, &payload);
            }
            let mut riff_size = body.len() as u32;
            if r.next(6) == 0 {
                riff_size += 1;
            }
            let mut v = b"RIFF".to_vec();
            v.extend(riff_size.to_le_bytes());
            v.extend(body);
            if r.next(10) == 0 {
                v.push(0);
            }
            v
        }
        4 => {
            let dib: u32 = [40u32, 124, 12, 108][r.next(4) as usize];
            let bpp: u16 = [1u16, 4, 8, 16, 24, 32][r.next(6) as usize];
            let comp: u32 = [0u32, 0, 0, 1, 3][r.next(5) as usize];
            let t = r.next(5);
            let total: usize = match t {
                0 => 54,
                1 => 53,
                2 => 138,
                3 => 100,
                _ => r.next(60) as usize,
            };
            let mut v = vec![0u8; total];
            if total >= 2 {
                v[0] = b'B';
                v[1] = b'M';
            }
            if total >= 18 {
                v[14..18].copy_from_slice(&dib.to_le_bytes());
            }
            if total >= 30 {
                v[28..30].copy_from_slice(&bpp.to_le_bytes());
            }
            if total >= 34 {
                v[30..34].copy_from_slice(&comp.to_le_bytes());
            }
            v
        }
        5 => {
            let mut v = png_fixed();
            let idx = r.next(v.len() as u64) as usize;
            let b = r.next(256) as u8;
            v[idx] = b;
            v
        }
        6 => {
            let sel = r.next(5);
            let mut v: Vec<u8> = match sel {
                0 => PNG_SIG.to_vec(),
                1 => {
                    let mut x = b"RIFF".to_vec();
                    let t = rb(r, 4);
                    x.extend(t);
                    x.extend(b"WEBP");
                    x
                }
                2 => b"BM".to_vec(),
                3 => vec![0xFF, 0xD8],
                _ => b"GIF89a".to_vec(),
            };
            let n = r.next(40);
            let t = rb(r, n);
            v.extend(t);
            v
        }
        _ => {
            let n = r.next(16);
            rb(r, n)
        }
    }
}

fn main() {
    let mut r = Lcg(1);
    for i in 0..1200 {
        let v = gen_header(&mut r);
        let sum: u64 = v.iter().map(|&b| b as u64).sum();
        let ok = header_proven_opaque(&v) as u8;
        println!("h {} {} {} {}", i, v.len(), sum, ok);
    }
    let mut r2 = Lcg(2);
    for i in 0..1200 {
        let n = 1 + r2.next(5);
        let mut s = String::new();
        for _ in 0..n {
            let f = FRAGS[r2.next(FRAGS.len() as u64) as usize];
            s.push_str(f);
        }
        match file_path(&s) {
            Ok(p) => println!("u {} OK {}", i, p.display()),
            Err(_) => println!("u {} ERR", i),
        }
    }
}
