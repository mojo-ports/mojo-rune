// Golden driver for crates/rune_text_raster/shared/sparse.mojo. Prints the same lines as
// shared_sparse_golden.mojo. run.sh copies this file next to two generated sources: sparse_body.rs
// (upstream atlas/sparse.rs and the backing.rs helpers, with the two imports they reach for rewired)
// and trim_ensure.rs (upstream atlas/trim.rs ensure_rows). The upstream files are not edited.
// The items below are the crate-root stand-ins that sparse.rs needs.
#![allow(warnings)]

pub type FxHashMap<K, V> = std::collections::HashMap<K, V>;

pub fn hash_usable_cap(n: usize) -> usize {
    n
}

pub mod sort_stub {
    use std::cmp::Ordering;
    // Stands in for rune_core::sort::small_sort_unstable_by. A stable sort gives the same order
    // as the unstable one whenever the keys are unique, which the generator guarantees.
    pub fn small_sort_unstable_by<T, F: FnMut(&T, &T) -> bool>(s: &mut [T], mut lt: F) {
        s.sort_by(|a, b| {
            if lt(a, b) {
                Ordering::Less
            } else if lt(b, a) {
                Ordering::Greater
            } else {
                Ordering::Equal
            }
        });
    }
}

pub mod atlas {
    pub const ATLAS_SIZE: u32 = 2048;
    pub const ATLAS_CPU_START_ROWS: u32 = 128;

    pub mod trim {
        #[allow(unused_imports)]
        use super::{ATLAS_CPU_START_ROWS, ATLAS_SIZE};
        include!("trim_ensure.rs");
    }

    pub mod sparse {
        include!("sparse_body.rs");
    }
}

use atlas::sparse::SparsePage;

type Upload = (u32, u32, u32, u32, Vec<u8>);

struct Rng(u64);

impl Rng {
    fn new(seed: u64) -> Rng {
        let mut r = Rng(seed);
        for _ in 0..16 {
            r.next();
        }
        r
    }

    fn next(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }

    fn below(&mut self, n: u64) -> u64 {
        self.next() % n
    }
}

fn fold(h: u64, v: u64) -> u64 {
    h.rotate_left(5) ^ v
}

fn hash_bytes(seed: u64, data: &[u8]) -> u64 {
    data.iter().fold(seed, |h, &b| fold(h, b as u64))
}

fn drain_hash(batches: &[Upload]) -> u64 {
    let mut h: u64 = 0;
    for (x, y, w, hh, b) in batches {
        h = fold(h, *x as u64);
        h = fold(h, *y as u64);
        h = fold(h, *w as u64);
        h = fold(h, *hh as u64);
        h = hash_bytes(h, b);
    }
    h
}

fn push_random(
    rng: &mut Rng,
    page: &mut SparsePage,
    seen: &mut Vec<usize>,
    bx: &mut Vec<u64>,
    by: &mut Vec<u64>,
    bs: &mut Vec<u64>,
) -> bool {
    let x = 1 + rng.below(40);
    let y = 1 + rng.below(40);
    let bordered = rng.below(3) == 0;
    let w = 1 + rng.below(6);
    let h = if bordered { w } else { 1 + rng.below(6) };
    let mut src: Vec<u8> = Vec::new();
    for _ in 0..(w * h) {
        src.push(rng.below(256) as u8);
    }
    let ix = if bordered { x + 1 } else { x };
    let iy = if bordered { y + 1 } else { y };
    let k = (ix | (iy << 16)) as usize;
    if seen.contains(&k) {
        return false;
    }
    seen.push(k);
    page.push(x as u32, y as u32, w as u32, h as u32, bordered, &src);
    if bordered {
        bx.push(x);
        by.push(y);
        bs.push(w);
    }
    true
}

fn run_case(i: u64) {
    let mut rng = Rng::new(i + 1);
    let mut page = SparsePage::default();
    let mut seen: Vec<usize> = Vec::new();
    let mut bx: Vec<u64> = Vec::new();
    let mut by: Vec<u64> = Vec::new();
    let mut bs: Vec<u64> = Vec::new();

    let n = 1 + rng.below(10);
    let mut pushes: u64 = 0;
    for _ in 0..n {
        if push_random(&mut rng, &mut page, &mut seen, &mut bx, &mut by, &mut bs) {
            pushes += 1;
        }
    }

    let mut nupd: u64 = 0;
    if !bx.is_empty() {
        nupd = rng.below(3);
    }
    for _ in 0..nupd {
        let j = rng.below(bx.len() as u64) as usize;
        let s = bs[j];
        let mut cov: Vec<u8> = Vec::new();
        for _ in 0..(s * s) {
            cov.push(rng.below(256) as u8);
        }
        page.update_bordered(bx[j] as u32, by[j] as u32, s as u32, &cov);
    }

    let mut scratch: Vec<u8> = Vec::new();
    let mut out1: Vec<Upload> = Vec::new();
    let (f1, na1) = page.drain_uploads(false, &mut scratch, |x, y, w, h, b: &[u8]| {
        out1.push((x, y, w, h, b.to_vec()))
    });
    let h1 = drain_hash(&out1);

    let force = rng.below(2) == 0;
    let extra = rng.below(4);
    let mut pushed2: u64 = 0;
    for _ in 0..extra {
        if push_random(&mut rng, &mut page, &mut seen, &mut bx, &mut by, &mut bs) {
            pushed2 += 1;
        }
    }
    let mut out2: Vec<Upload> = Vec::new();
    let (f2, na2) = page.drain_uploads(force, &mut scratch, |x, y, w, h, b: &[u8]| {
        out2.push((x, y, w, h, b.to_vec()))
    });
    let h2 = drain_hash(&out2);
    let tail = rng.below(3);
    for _ in 0..tail {
        push_random(&mut rng, &mut page, &mut seen, &mut bx, &mut by, &mut bs);
    }

    let mut pb: u64 = 0;
    for _ in 0..6 {
        let (mut x, mut y) = (0u64, 0u64);
        if !seen.is_empty() {
            let key = seen[rng.below(seen.len() as u64) as usize] as u64;
            x = key & 0xFFFF;
            y = key >> 16;
        }
        if rng.below(2) == 0 && x > 0 && y > 0 {
            x -= 1;
            y -= 1;
        }
        let allow = rng.below(2) == 0;
        pb = pb * 2 + page.contains_mask(x as u16, y as u16, allow) as u64;
    }

    let mut fh: u64 = 0;
    for _ in 0..4 {
        let (mut x, mut y) = (0u64, 0u64);
        if !seen.is_empty() {
            let key = seen[rng.below(seen.len() as u64) as usize] as u64;
            x = key & 0xFFFF;
            y = key >> 16;
        }
        let w = 1 + rng.below(6);
        let h = w;
        match page.find_mask(x as u32, y as u32, w as u32, h as u32) {
            Some(b) => fh = hash_bytes(fold(fh, 1), b),
            None => fh = fold(fh, 0),
        }
    }

    let mut blit = vec![0u8; 2048 * 64];
    page.blit_into(&mut blit);
    let bh = hash_bytes(0, &blit);

    let has_skip = rng.below(2) == 0;
    let sa = rng.below(60);
    let sb = rng.below(60);
    let mut data: Vec<u8> = Vec::new();
    let skip = if has_skip { Some((sa as u32, sb as u32)) } else { None };
    let pend = page.merge_into_cpu_data(&mut data, skip);
    let mh = hash_bytes(0, &data);
    let has_after = page.has_masks();

    let mut page2 = SparsePage::default();
    let nslots = rng.below(6);
    let mut sx: Vec<u64> = Vec::new();
    let mut sy: Vec<u64> = Vec::new();
    for _ in 0..nslots {
        let x = rng.below(50);
        let y = rng.below(50);
        let w = rng.below(8);
        let h = rng.below(8);
        let b = rng.below(2) == 0;
        page2.record_cpu_slot(x as u32, y as u32, w as u32, h as u32, b);
        sx.push(x);
        sy.push(y);
    }
    let mut cpu: Vec<u8> = Vec::new();
    for _ in 0..(2048 * 16) {
        cpu.push(rng.below(256) as u8);
    }
    let mut cprobe: u64 = 0;
    for _ in 0..4 {
        let (mut x, mut y) = (0u64, 0u64);
        if !sx.is_empty() {
            let j = rng.below(sx.len() as u64) as usize;
            x = sx[j];
            y = sy[j];
        }
        if rng.below(2) == 0 && x > 0 && y > 0 {
            x -= 1;
            y -= 1;
        }
        let allow = rng.below(2) == 0;
        cprobe = cprobe * 2 + page2.contains_cpu_slot(x as u16, y as u16, allow, 16) as u64;
    }
    page2.migrate_from_cpu(&cpu);
    let mut bl2 = vec![0u8; 2048 * 16];
    page2.blit_into(&mut bl2);

    let (pp, p0, p1) = match pend {
        Some((a, b)) => (1u64, a as u64, b as u64),
        None => (0u64, 0u64, 0u64),
    };
    let vals: Vec<u64> = vec![
        i,
        pushes,
        nupd,
        f1 as u64,
        na1 as u64,
        out1.len() as u64,
        h1,
        force as u64,
        pushed2,
        f2 as u64,
        na2 as u64,
        out2.len() as u64,
        h2,
        pb,
        fh,
        bh,
        pp,
        p0,
        p1,
        data.len() as u64,
        mh,
        has_after as u64,
        page2.has_masks() as u64,
        hash_bytes(0, &bl2),
        cprobe,
    ];
    let line: Vec<String> = vals.iter().map(|v| v.to_string()).collect();
    println!("{}", line.join(" "));
}

fn main() {
    for i in 0..1200u64 {
        run_case(i);
    }
}
