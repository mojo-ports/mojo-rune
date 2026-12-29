// Rust printer for the 52.4 shared types checked here: FaceKind (raster/windfoil.rs) and the
// GpuMaskScratch constructors, store_generation and cache state (raster/windfoil/cold.rs).
// The FaceKind enum is copied verbatim from upstream. GpuMaskScratch is copied from cold.rs, with
// `OutlineStore` replaced by a stand-in that keeps only the row budget and the generation counter
// (the same limit_rows clamp as outline/store.rs). The Mojo driver prints the same lines.
#![allow(warnings)]

use std::collections::HashMap;

pub const MAX_ROWS: u32 = 2048;

pub struct OutlineStore {
    pub max_rows: u32,
    generation: u64,
}

impl Default for OutlineStore {
    fn default() -> Self {
        Self { max_rows: MAX_ROWS, generation: 0 }
    }
}

impl OutlineStore {
    pub fn limit_rows(&mut self, rows: u32) {
        self.max_rows = rows.clamp(1, MAX_ROWS);
    }

    pub fn generation(&self) -> u64 {
        self.generation
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FaceKind {
    Plain,
    Color,
    Platform,
    Cjk,
    Hinted,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct HintMetrics {
    pub upem: f64,
    pub x_height: f64,
    pub cap_height: f64,
    pub max_y: f64,
    pub stem_height: f64,
}

type FaceKey = (u64, u32);
type HintKey = (u64, u32, u64);

pub struct GpuMaskScratch {
    store: OutlineStore,
    texels: Vec<[u32; 4]>,
    face_kinds: HashMap<FaceKey, FaceKind>,
    hint_metrics: HashMap<HintKey, Option<HintMetrics>>,
    pub bytes: Vec<u8>,
}

impl GpuMaskScratch {
    fn unbounded() -> Self {
        Self {
            store: OutlineStore::default(),
            texels: Vec::new(),
            face_kinds: HashMap::new(),
            hint_metrics: HashMap::new(),
            bytes: Vec::new(),
        }
    }

    pub fn with_max_rows(rows: u32) -> Self {
        let mut scratch = Self::default();
        scratch.store.limit_rows(rows);
        scratch
    }

    pub fn store_generation(&self) -> u64 {
        self.store.generation()
    }
}

impl Default for GpuMaskScratch {
    fn default() -> Self {
        let mut store = OutlineStore::default();
        store.limit_rows(64);
        Self {
            store,
            texels: Vec::new(),
            face_kinds: HashMap::new(),
            hint_metrics: HashMap::new(),
            bytes: Vec::new(),
        }
    }
}

fn draw(st: &mut u64) -> u64 {
    *st ^= *st << 13;
    *st ^= *st >> 7;
    *st ^= *st << 17;
    *st
}

fn main() {
    let kinds = [FaceKind::Plain, FaceKind::Color, FaceKind::Platform, FaceKind::Cjk, FaceKind::Hinted];
    for (i, k) in kinds.iter().enumerate() {
        println!("fk {} {:?} {} {}", i, k, (*k == *k) as u8, (*k == kinds[(i + 1) % 5]) as u8);
    }

    let d = GpuMaskScratch::default();
    println!("default max_rows {} generation {} texels {} bytes {} faces {} hints {}",
        d.store.max_rows, d.store_generation(), d.texels.len(), d.bytes.len(),
        d.face_kinds.len(), d.hint_metrics.len());
    let u = GpuMaskScratch::unbounded();
    println!("unbounded max_rows {} generation {}", u.store.max_rows, u.store_generation());

    let mut st: u64 = 88172645463325252;
    for i in 0..1000 {
        let r = draw(&mut st);
        let rows = (r & 0xFFFF_FFFF) as u32;
        let m = GpuMaskScratch::with_max_rows(rows);
        println!("wmr {} {} {} {}", i, rows, m.store.max_rows, m.store_generation());
    }

    let mut s = GpuMaskScratch::default();
    for i in 0..1000 {
        let font = draw(&mut st);
        let index = (draw(&mut st) & 0xFFFF) as u32;
        let kind = kinds[(draw(&mut st) % 5) as usize];
        s.face_kinds.insert((font & 0x7, index & 0x3), kind);
        let key = (font & 0x7, index & 0x3);
        let got = s.face_kinds.get(&key).copied();
        println!("fkey {} {} {:?} {:?} {}", i, s.face_kinds.len(), got, s.face_kinds.get(&(1, 0)).copied(), s.bytes.len());
    }

    let mut t = GpuMaskScratch::default();
    for i in 0..1000 {
        let coords = draw(&mut st);
        let hm = if i % 3 == 0 {
            None
        } else {
            Some(HintMetrics {
                upem: 1024.0,
                x_height: 500.0,
                cap_height: 700.0,
                max_y: 900.0,
                stem_height: (i % 7) as f64,
            })
        };
        t.hint_metrics.insert((1, 0, coords & 0x3), hm);
        let got = t.hint_metrics.get(&(1, 0, coords & 0x3)).copied();
        let (some, stem) = match got {
            Some(Some(h)) => (1, h.stem_height as i64),
            _ => (0, -1),
        };
        println!("hint {} {} {} {} {}", i, t.hint_metrics.len(), some, stem, t.texels.len());
    }
}
