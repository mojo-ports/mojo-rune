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
        match (cp, *self.0) {
            (0xf700..=0xf71a, 1 | 3) | (0xf884..=0xf89e, 2 | 3) => Some(GlyphId(cp)),
            (0xf700..=0xf71a, 4) => Some(GlyphId::NOTDEF),
            (0xf884..=0xf89e, 4) => Some(GlyphId(cp)),
            (_, 5) if cp % 2 == 0 => Some(GlyphId(cp)),
            _ => None,
        }
    }
}

#[derive(Clone, Copy)]
struct GlyphInfo {
    codepoint: char,
    gid: GlyphId,
}

include!(concat!(env!("THAI_ORACLE_DIR"), "/thai_pua.rs"));

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let marks = [
        0xe31, 0xe34, 0xe35, 0xe36, 0xe37, 0xe38, 0xe39, 0xe3a, 0xe47, 0xe48, 0xe49, 0xe4a, 0xe4b,
        0xe4c, 0xe4d, 0xe4e, 0xe1b, 0x61,
    ];
    for mode in 0..6 {
        for base in (0xe00..0xe60).chain([0x61]) {
            for a in marks {
                for b in marks {
                    for c in marks {
                        let mut glyphs = [base, a, b, c].map(|cp| GlyphInfo {
                            codepoint: char::from_u32(cp).unwrap(),
                            gid: GlyphId(cp as u16),
                        });
                        apply_pua_fallback(&Cmap(&mode), &mut glyphs);
                        for glyph in glyphs {
                            write!(out, "{} ", glyph.gid.0)?;
                        }
                        writeln!(out, ".")?;
                    }
                }
            }
        }
    }
    Ok(())
}
