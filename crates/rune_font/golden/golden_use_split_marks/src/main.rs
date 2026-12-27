use rune_unicode::Decomposed;
use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy, PartialEq, Eq)]
struct GlyphId(u16);

impl GlyphId {
    const NOTDEF: Self = Self(0);
}

struct Cmap<'a>(&'a usize);

impl Cmap<'_> {
    fn map(&self, ch: char) -> Option<GlyphId> {
        let cp = ch as u32;
        let mapped = match *self.0 {
            1 => true,
            2 => cp % 2 == 0,
            3 => cp % 2 != 0,
            4 => cp != 0x093c,
            5 => cp != 0x0f72,
            _ => false,
        };
        if mapped {
            Some(GlyphId((cp % 65535 + 1) as u16))
        } else if cp % 2 == 0 {
            None
        } else {
            Some(GlyphId::NOTDEF)
        }
    }
}

#[derive(Clone, Copy)]
struct GlyphInfo {
    codepoint: char,
    gid: GlyphId,
    cluster: u32,
    mask: u32,
}

struct FontError;

impl FontError {
    #[allow(non_upper_case_globals)]
    const ExpansionLimitExceeded: Self = Self;
}

fn try_reserve<T>(vec: &mut Vec<T>, additional: usize) -> Result<(), FontError> {
    vec.try_reserve(additional).map_err(|_| FontError)
}

include!(concat!(env!("USE_SPLIT_ORACLE_DIR"), "/use_split_marks.rs"));

fn test(out: &mut impl Write, cps: &[u32], mode: usize, limit: usize) -> io::Result<()> {
    let mut glyphs: Vec<_> = cps
        .iter()
        .enumerate()
        .map(|(index, &cp)| GlyphInfo {
            codepoint: char::from_u32(cp).unwrap(),
            gid: GlyphId(301 + index as u16),
            cluster: (50 - index) as u32,
            mask: 1 << index,
        })
        .collect();
    let mut scratch = vec![GlyphInfo {
        codepoint: 'x',
        gid: GlyphId(22),
        cluster: 23,
        mask: 67,
    }];
    let ok = decompose_split_marks(&Cmap(&mode), &mut glyphs, &mut scratch, limit).is_ok();
    write!(out, "{} ", u8::from(ok))?;
    for slots in [&glyphs, &scratch] {
        for slot in slots {
            write!(
                out,
                "{}:{}:{}:{} ",
                slot.codepoint as u32, slot.gid.0, slot.cluster, slot.mask
            )?;
        }
        write!(out, "|")?;
    }
    writeln!(out)
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    for cp in 0..0x110000 {
        if let Some(ch) = char::from_u32(cp) {
            if let Some((a, ga, b, gb)) = mapped_mark_split(&Cmap(&1), ch) {
                writeln!(out, "{cp} {} {} {} {}", a as u32, ga.0, b as u32, gb.0)?;
            }
        }
    }
    writeln!(out, ".")?;
    let reps = [
        0x61, 0x344, 0x958, 0x9cb, 0xb48, 0xd4c, 0xddd, 0xf73, 0x1d160,
    ];
    for a in reps {
        for b in reps {
            for c in reps {
                for mode in 0..6 {
                    for limit in [0, 3, 4, 6] {
                        test(&mut out, &[a, b, c], mode, limit)?;
                    }
                }
            }
        }
    }
    test(&mut out, &[], 1, 0)
}
