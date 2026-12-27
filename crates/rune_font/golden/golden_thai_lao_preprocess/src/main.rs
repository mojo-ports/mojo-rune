use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy, Eq, PartialEq)]
struct GlyphId(u16);

impl GlyphId {
    const NOTDEF: Self = Self(0);
}

struct Cmap<'a>(&'a u16);

impl Cmap<'_> {
    fn map(&self, ch: char) -> Option<GlyphId> {
        let cp = ch as u16;
        let mode = *self.0;
        let mapped = match cp {
            0x0e32 | 0x0e4d => mode & 1 != 0,
            0x0eb2 | 0x0ecd => mode & 2 != 0,
            0xf700..=0xf71a => mode & 4 != 0,
            0xf884..=0xf89e => mode & 8 != 0,
            _ => false,
        };
        if mapped {
            Some(GlyphId(cp))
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
    env!("THAI_LAO_PREPROCESS_ORACLE_DIR"),
    "/thai_lao_preprocess.rs"
));

fn test(
    out: &mut impl Write,
    cps: &[u32],
    mode: u16,
    flags: usize,
    max_len: usize,
) -> io::Result<()> {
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
            source,
        })
        .collect();
    let mut scratch = vec![GlyphInfo {
        codepoint: 'x',
        gid: GlyphId(555),
        cluster: 70,
        source: 777,
    }];
    let ok = preprocess(
        &Cmap(&mode),
        &mut glyphs,
        &mut scratch,
        flags & 1 != 0,
        flags & 2 != 0,
        max_len,
    )
    .is_ok();
    write!(out, "{} ", u8::from(ok))?;
    for slots in [&glyphs, &scratch] {
        for slot in slots {
            write!(
                out,
                "{}:{}:{}:{} ",
                slot.codepoint as u32, slot.gid.0, slot.cluster, slot.source
            )?;
        }
        write!(out, "|")?;
    }
    writeln!(out)
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let reps = [0x61, 0xe0d, 0xe1b, 0xe33, 0xe38, 0xe3a, 0xe48, 0xeb3, 0xec8];
    for a in reps {
        for b in reps {
            for c in reps {
                for mode in 0..16 {
                    for flags in 0..4 {
                        for limit in [2, 6] {
                            test(&mut out, &[a, b, c], mode, flags, limit)?;
                        }
                    }
                }
            }
        }
    }
    test(&mut out, &[], 0, 0, 0)?;
    for len in [31, 32, 33, 132] {
        let cps = (0..len)
            .map(|i| [0xe48, 0xe3a, 0xe38][i % 3])
            .collect::<Vec<_>>();
        test(&mut out, &cps, 15, 0, len)?;
    }
    Ok(())
}
