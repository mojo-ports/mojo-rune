use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy, PartialEq, Eq)]
struct GlyphId(u16);

impl GlyphId {
    const NOTDEF: Self = Self(0);
}

struct Cmap<'a>(&'a Option<GlyphId>);

impl Cmap<'_> {
    fn map(&self, ch: char) -> Option<GlyphId> {
        assert_eq!(ch, '\u{17c1}');
        *self.0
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

include!(concat!(env!("KHMER_MATRA_ORACLE_DIR"), "/khmer_matras.rs"));

fn slot(index: usize, cp: u32, mapped: bool) -> GlyphInfo {
    GlyphInfo {
        gid: GlyphId(if mapped { 100 + index as u16 } else { 0 }),
        codepoint: char::from_u32(cp).unwrap(),
        cluster: 29 - index as u32,
        mask: 1 << index,
    }
}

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

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let sources = [
        0x1780, 0x17bd, 0x17be, 0x17bf, 0x17c0, 0x17c1, 0x17c3, 0x17c4, 0x17c5, 0x17c6,
    ];
    for prefix in [None, Some(GlyphId(0)), Some(GlyphId(301))] {
        for a in sources {
            for b in sources {
                for c in sources {
                    for mask in 0..8 {
                        for limit in 0..7 {
                            let mut glyphs: Vec<_> = [a, b, c]
                                .into_iter()
                                .enumerate()
                                .map(|(i, cp)| slot(i, cp, mask & (1 << i) != 0))
                                .collect();
                            let mut scratch = vec![slot(7, 0x61, true)];
                            let result =
                                split_matras(&Cmap(&prefix), &mut glyphs, &mut scratch, limit);
                            write!(out, "{} ", u8::from(result.is_ok()))?;
                            print_slots(&mut out, &glyphs)?;
                            print_slots(&mut out, &scratch)?;
                            writeln!(out)?;
                        }
                    }
                }
            }
        }
    }
    Ok(())
}
