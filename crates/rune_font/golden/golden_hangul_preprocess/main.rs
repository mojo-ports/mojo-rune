use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy)]
struct GlyphId(u16);

struct Cmap<'a>(&'a usize);

impl Cmap<'_> {
    fn map(&self, ch: char) -> Option<GlyphId> {
        let cp = ch as u16;
        match *self.0 {
            1 => Some(GlyphId(cp)),
            2 if (0x1100..=0x11ff).contains(&cp) => Some(GlyphId(cp)),
            3 if (0xac00..=0xd7a3).contains(&cp) => Some(GlyphId(cp)),
            4 if cp != 0xac00 => Some(GlyphId(cp)),
            5 if cp != 0xac01 => Some(GlyphId(cp)),
            6 if cp != 0x11a8 => Some(GlyphId(cp)),
            7 => Some(GlyphId(0)),
            _ => None,
        }
    }
}

#[derive(Clone, Copy)]
struct GlyphInfo {
    codepoint: char,
    gid: GlyphId,
    cluster: u32,
    mask: u32,
    source: usize,
}

struct FontError;

impl FontError {
    #[allow(non_upper_case_globals)]
    const ExpansionLimitExceeded: Self = Self;
}

fn try_reserve<T>(vec: &mut Vec<T>, additional: usize) -> Result<(), FontError> {
    vec.try_reserve(additional).map_err(|_| FontError)
}

include!(concat!(
    env!("HANGUL_PREPROCESS_ORACLE_DIR"),
    "/hangul_preprocess.rs"
));

fn test(out: &mut impl Write, cps: &[u32], mode: usize, max_len: usize) -> io::Result<()> {
    let mut glyphs: Vec<_> = cps
        .iter()
        .enumerate()
        .map(|(source, &cp)| GlyphInfo {
            codepoint: char::from_u32(cp).unwrap(),
            gid: GlyphId(source as u16 + 100),
            cluster: if mode % 2 == 0 {
                source as u32
            } else {
                (cps.len() - source / 2) as u32
            },
            mask: 1 << (source % 7),
            source,
        })
        .collect();
    let mut scratch = vec![GlyphInfo {
        codepoint: 'x',
        gid: GlyphId(555),
        cluster: 70,
        mask: 62,
        source: 777,
    }];
    let ok = preprocess(&Cmap(&mode), &mut glyphs, &mut scratch, max_len).is_ok();
    write!(out, "{} ", u8::from(ok))?;
    for slots in [&glyphs, &scratch] {
        for slot in slots {
            write!(
                out,
                "{}:{}:{}:{}:{} ",
                slot.codepoint as u32, slot.gid.0, slot.cluster, slot.mask, slot.source
            )?;
        }
        write!(out, "|")?;
    }
    writeln!(out)
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let reps = [
        0x61, 0x1100, 0xa960, 0x1160, 0x1161, 0xd7b0, 0x11a8, 0xd7cb, 0xac00, 0xac01, 0xd7a3,
        0x302e,
    ];
    for a in reps {
        for b in reps {
            for c in reps {
                for mode in 0..8 {
                    for limit in [0, 2, 3, 9] {
                        test(&mut out, &[a, b, c], mode, limit)?;
                    }
                }
            }
        }
    }
    test(&mut out, &[], 7, 0)?;
    let extended = [
        0x1100, 0xa960, 0x1161, 0xd7b0, 0x11a8, 0xd7cb, 0x302e, 0xac00, 0x11a8, 0x1100, 0x1161,
        0x11a8,
    ];
    for mode in 0..8 {
        test(&mut out, &extended, mode, 40)?;
    }
    Ok(())
}
