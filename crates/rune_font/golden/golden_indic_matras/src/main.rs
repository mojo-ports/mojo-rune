use rune_font::{IndicCategory, IndicScript, indic_category as categorize};
use rune_unicode::Decomposed;
use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy)]
struct GlyphId(u16);

struct Cmap<'a>(&'a usize);

impl Cmap<'_> {
    fn map(&self, ch: char) -> Option<GlyphId> {
        let cp = ch as u16;
        match *self.0 {
            0 => None,
            1 => Some(GlyphId(cp)),
            2 => Some(GlyphId(0)),
            3 if cp % 2 == 0 => Some(GlyphId(cp)),
            4 if cp % 2 != 0 => Some(GlyphId(cp)),
            5 if cp != 0x0dd9 => Some(GlyphId(cp)),
            6 if cp != 0x0ddc => Some(GlyphId(cp)),
            _ => None,
        }
    }
}

#[derive(Clone, Copy)]
struct GlyphInfo {
    gid: GlyphId,
    codepoint: char,
    indic_cat: u8,
    cluster: u32,
}

struct FontError;

impl FontError {
    #[allow(non_upper_case_globals)]
    const ExpansionLimitExceeded: Self = Self;
}

fn try_reserve<T>(vec: &mut Vec<T>, additional: usize) -> Result<(), FontError> {
    vec.try_reserve(additional).map_err(|_| FontError)
}

include!(concat!(env!("INDIC_MATRA_ORACLE_DIR"), "/indic_matras.rs"));

fn print_slots(out: &mut impl Write, slots: &[GlyphInfo]) -> io::Result<()> {
    for slot in slots {
        write!(
            out,
            "{}:{}:{}:{} ",
            slot.codepoint as u32, slot.gid.0, slot.indic_cat, slot.cluster
        )?;
    }
    write!(out, "|")
}

fn test(
    out: &mut impl Write,
    script: IndicScript,
    chars: &[u32],
    mode: usize,
    limit: usize,
) -> io::Result<()> {
    let mut glyphs: Vec<_> = chars
        .iter()
        .enumerate()
        .map(|(id, &cp)| GlyphInfo {
            gid: GlyphId(300 + id as u16),
            codepoint: char::from_u32(cp).unwrap(),
            indic_cat: if id % 2 == 1 { 6 } else { 0 },
            cluster: (100 - id) as u32,
        })
        .collect();
    let mut scratch = vec![GlyphInfo {
        gid: GlyphId(87),
        codepoint: 'x',
        indic_cat: 8,
        cluster: 34,
    }];
    let result = split_two_part_matras(&Cmap(&mode), &mut glyphs, &mut scratch, script, limit);
    write!(out, "{} ", u8::from(result.is_ok()))?;
    print_slots(out, &glyphs)?;
    print_slots(out, &scratch)?;
    writeln!(out)
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let scripts = [
        IndicScript::Devanagari,
        IndicScript::Bengali,
        IndicScript::Gurmukhi,
        IndicScript::Gujarati,
        IndicScript::Oriya,
        IndicScript::Tamil,
        IndicScript::Telugu,
        IndicScript::Kannada,
        IndicScript::Malayalam,
        IndicScript::Sinhala,
    ];
    for (index, script) in scripts.into_iter().enumerate() {
        let base = 0x0900 + index as u32 * 0x80;
        for cp in base - 1..=base + 0x80 {
            for mode in 0..7 {
                for limit in 0..8 {
                    test(&mut out, script, &[0x61, cp, cp], mode, limit)?;
                }
            }
        }
    }
    test(&mut out, IndicScript::Sinhala, &[], 1, 0)?;
    test(
        &mut out,
        IndicScript::Sinhala,
        &[0x0dda, 0x0ddd, 0x0dde],
        1,
        12,
    )
}
