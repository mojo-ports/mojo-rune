use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy, PartialEq, Eq)]
struct GlyphId(u16);

impl GlyphId {
    const NOTDEF: Self = Self(0);
}

struct Cmap<'a>(&'a u32);

impl Cmap<'_> {
    fn map(&self, ch: char) -> Option<GlyphId> {
        let index = match ch {
            '\u{0e4d}' => 0,
            '\u{0e32}' => 1,
            '\u{0ecd}' => 2,
            '\u{0eb2}' => 3,
            _ => panic!("unexpected mapping query"),
        };
        if self.0 & (1 << index) != 0 {
            Some(GlyphId(ch as u16 + 1))
        } else if index % 2 == 0 {
            Some(GlyphId::NOTDEF)
        } else {
            None
        }
    }
}

#[derive(Clone, Copy)]
struct GlyphInfo {
    gid: GlyphId,
    codepoint: char,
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

include!(concat!(env!("SARA_AM_ORACLE_DIR"), "/sara_am.rs"));

fn print_slots(out: &mut impl Write, slots: &[GlyphInfo]) -> io::Result<()> {
    for slot in slots {
        write!(
            out,
            "{}:{}:{}:{} ",
            u32::from(slot.codepoint),
            slot.gid.0,
            slot.cluster,
            slot.mask
        )?;
    }
    write!(out, "|")
}

fn test(out: &mut impl Write, chars: &[u32], mode: u32, limit: usize) -> io::Result<()> {
    let mut glyphs: Vec<_> = chars
        .iter()
        .enumerate()
        .map(|(index, &cp)| GlyphInfo {
            gid: GlyphId(100 + index as u16),
            codepoint: char::from_u32(cp).unwrap(),
            cluster: if mode % 2 == 0 {
                index as u32
            } else {
                7 - index as u32 / 2
            },
            mask: 1 << index,
        })
        .collect();
    let mut scratch = vec![GlyphInfo {
        gid: GlyphId(13),
        codepoint: 'x',
        cluster: 11,
        mask: 139,
    }];
    let result = decompose_sara_am(&Cmap(&mode), &mut glyphs, &mut scratch, limit);
    write!(out, "{} ", u8::from(result.is_ok()))?;
    print_slots(out, &glyphs)?;
    print_slots(out, &scratch)?;
    writeln!(out)
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let sources = [0x61, 0x0e01, 0x0e33, 0x0eb3, 0x0e48, 0x0ec8, 0x0e3b, 0x0e32];
    for a in sources {
        for b in sources {
            for c in sources {
                for d in sources {
                    for mode in 0..16 {
                        for limit in [3, 4, 8] {
                            test(&mut out, &[a, b, c, d], mode, limit)?;
                        }
                    }
                }
            }
        }
    }
    test(&mut out, &[], 15, 0)?;
    test(
        &mut out,
        &[0xe01, 0xe48, 0xe49, 0xe4a, 0xec8, 0xe33, 0xeb3],
        15,
        9,
    )
}
