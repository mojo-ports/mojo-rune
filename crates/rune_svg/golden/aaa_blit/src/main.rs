// Aaa blit golden (step 69.9): Rust printer for aaa/blit.rs (blit_trapezoid_row over generated
// trapezoids into a small mask). main.mojo prints the same text; run.sh diffs them. The mask
// type is copied from aaa/mod.rs (AaaMask, its at and span methods) because mod.rs pulls in the
// raster and scan modules, which this golden does not need. Inputs come from a shared xorshift64
// stream and 16.16 fixed-point values.
#![allow(dead_code, unused_imports)]

#[path = "../../../../../upstream/src/crates/rune-svg/src/geom.rs"]
mod geom;
#[path = "../../../../../upstream/src/crates/rune-svg/src/path_stroke/mod.rs"]
mod path_stroke;
#[path = "../../../../../upstream/src/crates/rune-svg/src/aaa/edge.rs"]
mod edge;
#[path = "../../../../../upstream/src/crates/rune-svg/src/aaa/blit.rs"]
mod blit;

use blit::{RowScratch, blit_trapezoid_row};

const N: usize = 1000;

struct AaaMask<'a> {
    w: usize,
    left: i32,
    top: i32,
    data: &'a mut [u8],
}

impl AaaMask<'_> {
    fn at(&mut self, y: i32, x: i32) -> Option<&mut u8> {
        let i = 1 + (y - self.top) as i64 * self.w as i64 + (x - self.left) as i64;
        usize::try_from(i).ok().and_then(|i| self.data.get_mut(i))
    }

    #[inline]
    fn span_mut(&mut self, y: i32, x: i32, len: usize) -> &mut [u8] {
        self.span_mut_with_skip(y, x, len).1
    }

    #[inline]
    fn span_mut_with_skip(&mut self, y: i32, x: i32, len: usize) -> (usize, &mut [u8]) {
        if len == 0 {
            return (0, &mut []);
        }
        let dy = i64::from(y) - i64::from(self.top);
        let dx = i64::from(x) - i64::from(self.left);
        let Ok(w) = i64::try_from(self.w) else {
            return (0, &mut []);
        };
        let Some(start) = dy.checked_mul(w).and_then(|row| row.checked_add(dx + 1)) else {
            return (0, &mut []);
        };
        let data_len = self.data.len();
        if start >= 0 {
            let lo = usize::try_from(start).unwrap_or(data_len).min(data_len);
            let hi = lo.saturating_add(len).min(data_len);
            return (0, &mut self.data[lo..hi]);
        }
        let skip = start.unsigned_abs();
        if skip >= len as u64 {
            return (0, &mut []);
        }
        let skip_u = skip as usize;
        let hi = (len - skip_u).min(data_len);
        (skip_u, &mut self.data[..hi])
    }
}

fn next(s: &mut u64) -> u64 {
    let mut x = *s;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *s = x;
    x
}

fn coord(s: &mut u64) -> i32 {
    (next(s) % 2228224) as i64 as i32 - 131072
}

fn slope(s: &mut u64) -> i32 {
    if next(s) % 8 == 0 {
        return i32::MAX;
    }
    (next(s) % 131073) as i64 as i32 - 65536
}

fn main() {
    let mut s: u64 = 88172645463325252;
    let (w, h) = (24usize, 3usize);
    for i in 0..N {
        let mut buf = vec![0u8; w * h + 2];
        let left = (next(&mut s) % 5) as i32 - 2;
        let top = 0i32;
        let calls = 1 + next(&mut s) % 4;
        let mut row = RowScratch::default();
        {
            let mut mask = AaaMask { w, left, top, data: &mut buf[..] };
            for _ in 0..calls {
                let y = (next(&mut s) % 5) as i32 - 1;
                let (ul, ur, ll, lr) = (coord(&mut s), coord(&mut s), coord(&mut s), coord(&mut s));
                let (l_dy, r_dy) = (slope(&mut s), slope(&mut s));
                let full = if next(&mut s) % 2 == 0 { 255 } else { (next(&mut s) % 256) as i32 };
                let no_real = next(&mut s) % 4 == 0;
                blit_trapezoid_row(&mut mask, &mut row, y, ul, ur, ll, lr, l_dy, r_dy, full as u8, no_real);
            }
        }
        let vals: Vec<String> = buf.iter().map(|b| b.to_string()).collect();
        println!("case {} {}", i, vals.join(" "));
    }
}
