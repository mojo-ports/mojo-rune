use rune_font::{IndicCategory, IndicScript, MAX_SYLLABLE_LEN, indic_category as categorize};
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
    indic_pos: u8,
    syllable: u8,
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

include!(concat!(
    env!("INDIC_PREPROCESS_ORACLE_DIR"),
    "/indic_preprocess.rs"
));

fn print_slots(out: &mut impl Write, slots: &[GlyphInfo]) -> io::Result<()> {
    for slot in slots {
        write!(
            out,
            "{}:{}:{}:{}:{}:{} ",
            slot.codepoint as u32,
            slot.gid.0,
            slot.indic_cat,
            slot.indic_pos,
            slot.syllable,
            slot.cluster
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
            indic_cat: if chars.len() < 256 && id % 4 == 1 {
                6
            } else {
                0
            },
            indic_pos: 19,
            syllable: 114,
            cluster: (100 + id / 2) as u32,
        })
        .collect();
    let mut scratch = vec![GlyphInfo {
        gid: GlyphId(87),
        codepoint: 'x',
        indic_cat: 8,
        indic_pos: 5,
        syllable: 31,
        cluster: 34,
    }];
    let result = preprocess(&Cmap(&mode), &mut glyphs, &mut scratch, script, limit);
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
                for limit in [0, 3, 9] {
                    test(&mut out, script, &[base + 5, cp, cp], mode, limit)?;
                }
            }
        }
    }
    test(&mut out, IndicScript::Sinhala, &[], 1, 0)?;
    test(
        &mut out,
        IndicScript::Sinhala,
        &[0x0d9a, 0x0dda, 0x0ddd, 0x0dde],
        1,
        12,
    )?;
    test(&mut out, IndicScript::Devanagari, &[0x61; 520], 1, 0)?;
    let mut capped = vec![0x0902; 520];
    capped[0] = 0x0915;
    test(&mut out, IndicScript::Devanagari, &capped, 1, 520)
}
