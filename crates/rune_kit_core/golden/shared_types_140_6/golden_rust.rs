// Golden printer for the part 140.6 shared types. Transcribes, line for line, the upstream items
// MathSrcKey, MathKey, BorrowedMathKey, the MathSrcRef / MathKeyRef key views, math_key_eq (the
// `PartialEq for dyn MathKeyRef`), waiting_bytes and merge_waiting from
// rune-kit-core/src/math/mod.rs and collect.rs. mod.rs cannot be included on its own (it depends on
// the sandbox, the worker and the cache), so the bodies are copied and `Arc<str>` becomes `String`.
// Output is compared byte for byte with golden.mojo. Built and run by run.sh in this directory.

use std::cmp::Ordering;

const MAX_WAITING_PER_ROW: usize = 256;
const MAX_WAITING_BYTES_PER_ROW: usize = 64 * 1024;
const TEXTSTYLE_PREFIX: &str = "\\textstyle ";

#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord)]
struct MathSrcKey {
    src: String,
    display: bool,
}

#[allow(dead_code)]
trait MathSrcRef {
    fn as_parts(&self) -> (&str, bool);
}

impl MathSrcRef for MathSrcKey {
    fn as_parts(&self) -> (&str, bool) {
        (&self.src, self.display)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct MathKey {
    src: String,
    display: bool,
    em_bits: u32,
    ink: [u8; 4],
    scale_bits: u32,
}

impl MathKey {
    fn src_key(&self) -> MathSrcKey {
        MathSrcKey { src: self.src.clone(), display: self.display }
    }

    fn ratex_tex(&self) -> String {
        if self.display {
            self.src.clone()
        } else {
            let mut out = String::with_capacity(TEXTSTYLE_PREFIX.len() + self.src.len());
            out.push_str(TEXTSTYLE_PREFIX);
            out.push_str(&self.src);
            out
        }
    }
}

struct BorrowedMathKey<'a> {
    src: &'a str,
    display: bool,
    em_bits: u32,
    ink: [u8; 4],
    scale_bits: u32,
}

impl<'a> BorrowedMathKey<'a> {
    fn to_owned_key(&self) -> MathKey {
        MathKey {
            src: self.src.to_string(),
            display: self.display,
            em_bits: self.em_bits,
            ink: self.ink,
            scale_bits: self.scale_bits,
        }
    }
}

trait MathKeyRef {
    fn key_parts(&self) -> (&str, bool, u32, [u8; 4], u32);
}

impl MathKeyRef for MathKey {
    fn key_parts(&self) -> (&str, bool, u32, [u8; 4], u32) {
        (self.src.as_ref(), self.display, self.em_bits, self.ink, self.scale_bits)
    }
}

impl MathKeyRef for BorrowedMathKey<'_> {
    fn key_parts(&self) -> (&str, bool, u32, [u8; 4], u32) {
        (self.src, self.display, self.em_bits, self.ink, self.scale_bits)
    }
}

fn math_key_eq(a: &MathKey, b: &BorrowedMathKey) -> bool {
    let a: &dyn MathKeyRef = a;
    let b: &dyn MathKeyRef = b;
    a.key_parts() == b.key_parts()
}

#[allow(dead_code)]
fn waiting_bytes(waiting: &[(MathSrcKey, u64)]) -> usize {
    waiting.iter().map(|(k, _)| k.src.len()).sum()
}

fn merge_waiting(
    dst: &mut Vec<(MathSrcKey, u64)>,
    dst_bytes: &mut usize,
    waiting_gen: &mut Option<u64>,
    overflow_gen: &mut Option<u64>,
    incoming: Vec<(MathSrcKey, u64)>,
    start_gen: u64,
) {
    if let Some(since) = overflow_gen {
        *since = (*since).min(start_gen);
        return;
    }
    if incoming.is_empty() {
        return;
    }
    let earliest = waiting_gen.map_or(start_gen, |g| g.min(start_gen));
    *waiting_gen = Some(earliest);
    if dst.is_empty() {
        let total = incoming.iter().fold(0usize, |acc, (k, _)| acc.saturating_add(k.src.len()));
        if incoming.len() <= MAX_WAITING_PER_ROW && total <= MAX_WAITING_BYTES_PER_ROW {
            *dst = incoming;
            *dst_bytes = total;
            return;
        }
    }
    let mut lo = 0usize;
    for (src_key, seen) in incoming {
        match dst[lo..].binary_search_by(|(k, _)| k.cmp(&src_key)) {
            Ok(rel) => {
                let idx = lo + rel;
                if seen < dst[idx].1 {
                    dst[idx].1 = seen;
                }
                lo = idx + 1;
            }
            Err(rel) => {
                let idx = lo + rel;
                let next_bytes = dst_bytes.saturating_add(src_key.src.len());
                if dst.len() >= MAX_WAITING_PER_ROW || next_bytes > MAX_WAITING_BYTES_PER_ROW {
                    *overflow_gen = Some(earliest);
                    return;
                }
                dst.insert(idx, (src_key, seen));
                *dst_bytes = next_bytes;
                lo = idx + 1;
            }
        }
    }
}

// Generator: same LCG as golden/math_wire, so both sides draw the same numbers in the same order.
struct G(u64);

impl G {
    fn p(&mut self, k: u64) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0 % k
    }
}

// 2400 keys in sorted order: (s0000, false), (s0000, true), (s0001, false), ...
fn pool() -> Vec<MathSrcKey> {
    let mut v = Vec::new();
    for i in 0..1200usize {
        let src = format!("s{:04}{}", i, "x".repeat((i * 37) % 300));
        v.push(MathSrcKey { src: src.clone(), display: false });
        v.push(MathSrcKey { src, display: true });
    }
    v
}

fn subset(g: &mut G, pool: &[MathSrcKey], pct: u64) -> Vec<(MathSrcKey, u64)> {
    let mut out = Vec::new();
    for k in pool {
        if g.p(100) < pct {
            out.push((k.clone(), g.p(50)));
        }
    }
    out
}

fn main() {
    let pool = pool();
    let mut g = G(2024);

    // Section A: ordering and equality of MathSrcKey.
    for i in 0..1200 {
        let a = &pool[g.p(2400) as usize];
        let b = &pool[g.p(2400) as usize];
        let lt = (a < b) as u8;
        let eq = (a == b) as u8;
        let cmp = match a.cmp(b) {
            Ordering::Less => 0,
            Ordering::Equal => 1,
            Ordering::Greater => 2,
        };
        println!("ord {} {} {} {}", i, lt, eq, cmp);
    }

    // Section B: MathKey views, ratex_tex and the borrowed-key equality.
    for i in 0..1200 {
        let src = pool[g.p(2400) as usize].src.clone();
        let display = g.p(2) == 1;
        let em = [0x4148_0000u32, 0x4000_0000, 0x42C8_0000, 0x3F80_0000][g.p(4) as usize];
        let ink = [g.p(256) as u8, g.p(256) as u8, g.p(256) as u8, g.p(256) as u8];
        let scale = [0x3F80_0000u32, 0x3C23_D70A, 0x4000_0000][g.p(3) as usize];
        let k = MathKey { src, display, em_bits: em, ink, scale_bits: scale };
        let sk = k.src_key();
        let rt = k.ratex_tex();
        println!(
            "mk {} {} {} {},{},{},{} {} {} {} {}",
            i, display as u8, em, ink[0], ink[1], ink[2], ink[3], scale, sk.display as u8,
            sk.src.len(), rt
        );
        let c = g.p(3);
        let mut b_display = display;
        let mut b_em = em;
        if c == 0 {
            b_display = !display;
        } else if c == 1 {
            b_em = em ^ 1;
        }
        let b = BorrowedMathKey { src: &k.src, display: b_display, em_bits: b_em, ink, scale_bits: scale };
        println!(
            "bor {} {} {}",
            i, math_key_eq(&k, &b) as u8, (k == b.to_owned_key()) as u8
        );
    }

    // Section C: waiting_bytes over random subsets.
    for i in 0..1200 {
        let pct = [0u64, 2, 10, 40, 90][g.p(5) as usize];
        let s = subset(&mut g, &pool, pct);
        println!("bytes {} {} {}", i, s.len(), waiting_bytes(&s));
    }

    // Section D: merge_waiting, with the caller's state threaded through each case.
    for i in 0..1200 {
        let pct1 = [0u64, 1, 6, 25][g.p(4) as usize];
        let mut dst = subset(&mut g, &pool, pct1);
        let mut dst_bytes = waiting_bytes(&dst);
        let mut waiting_gen: Option<u64> = if g.p(3) == 0 { None } else { Some(g.p(50)) };
        let mut overflow_gen: Option<u64> = if g.p(4) == 0 { Some(g.p(50)) } else { None };
        let pct2 = [0u64, 2, 10, 40, 90][g.p(5) as usize];
        let incoming = subset(&mut g, &pool, pct2);
        let start_gen = g.p(50);
        merge_waiting(
            &mut dst, &mut dst_bytes, &mut waiting_gen, &mut overflow_gen, incoming, start_gen,
        );
        let w = match waiting_gen {
            Some(v) => v.to_string(),
            None => "-".to_string(),
        };
        let o = match overflow_gen {
            Some(v) => v.to_string(),
            None => "-".to_string(),
        };
        println!("merge {} {} {} {} {}", i, dst_bytes, w, o, dst.len());
        for (k, seen) in &dst {
            println!("  {} {} {} {}", &k.src[1..5], k.src.len(), k.display as u8, seen);
        }
    }
}
