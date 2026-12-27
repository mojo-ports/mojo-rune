use rune_font::{IndicCategory, IndicScript, MAX_SYLLABLE_LEN, indic_category as categorize};
use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy)]
struct GlyphInfo {
    codepoint: char,
    indic_cat: u8,
}

include!(concat!(
    env!("INDIC_SYLLABLE_ORACLE_DIR"),
    "/indic_syllable.rs"
));

fn slot(cp: u32, indic_cat: u8) -> GlyphInfo {
    GlyphInfo {
        codepoint: char::from_u32(cp).unwrap(),
        indic_cat,
    }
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
        let mut reps = [slot(0x61, 0); 14];
        for cp in (base..base + 0x80).chain([0x200c, 0x200d, 0x25cc]) {
            let g = slot(cp, 0);
            let category = categorize(g.codepoint, script) as usize;
            if reps[category].codepoint == 'a' {
                reps[category] = g;
            }
        }
        for a in reps {
            for b in reps {
                for c in reps {
                    for d in reps {
                        writeln!(out, "{}", scan_syllable(&[a, b, c, d], 0, script))?;
                    }
                }
            }
        }
        let marks = vec![
            reps[13], reps[6], reps[10], reps[10], reps[1], reps[4], reps[5], reps[11], reps[2],
        ];
        for start in 0..marks.len() {
            writeln!(out, "{}", scan_syllable(&marks, start, script))?;
        }
    }

    let script = IndicScript::Devanagari;
    for a in 0..16 {
        for b in 0..16 {
            for c in 0..16 {
                for d in 0..16 {
                    let glyphs = [
                        slot(0x0915, a),
                        slot(0x094d, b),
                        slot(0x0930, c),
                        slot(0x093f, d),
                    ];
                    writeln!(out, "{}", scan_syllable(&glyphs, 0, script))?;
                }
            }
        }
    }
    let mut capped = vec![slot(0x0902, 0); 520];
    capped[0] = slot(0x0915, 0);
    for start in [0, 1, 255, 256, 519] {
        writeln!(out, "{}", scan_syllable(&capped, start, script))?;
    }
    Ok(())
}
