use rune_font::{IndicScript, compute_joining_masks, indic_category, joining_type};
use std::io::{self, BufWriter, Write};

fn main() -> io::Result<()> {
    let mut stdout = BufWriter::new(io::stdout().lock());
    for block in 0..0x1100 {
        let start = block * 256;
        for cp in start..start + 256 {
            if let Some(ch) = char::from_u32(cp) {
                write!(stdout, "{}", joining_type(ch) as u8)?;
            }
        }
        writeln!(stdout)?;
    }

    // U, L, R, D, Alaph, Dalath/Rish, T, ZWJ, ZWNJ, Tatweel, plus two
    // category fallback marks above the end of the packed table.
    let alphabet = [
        'x',
        '\u{a872}',
        '\u{627}',
        '\u{628}',
        '\u{710}',
        '\u{715}',
        '\u{64e}',
        '\u{200d}',
        '\u{200c}',
        '\u{640}',
        '\u{e0100}',
        '\u{e0020}',
    ];
    for syriac in [false, true] {
        for a in alphabet {
            for b in alphabet {
                for c in alphabet {
                    for d in alphabet {
                        let chars = [a, b, c, d];
                        let mut masks = [255; 5];
                        compute_joining_masks(&chars, syriac, &mut masks);
                        writeln!(
                            stdout,
                            "{} {} {} {} {}",
                            masks[0], masks[1], masks[2], masks[3], masks[4]
                        )?;
                    }
                }
            }
        }
    }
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
    for script in scripts {
        for cp in (0x08FF..0x0E01).chain([0x200C, 0x200D, 0x25CC]) {
            let ch = char::from_u32(cp).unwrap();
            writeln!(stdout, "{}", indic_category(ch, script) as u8)?;
        }
    }
    Ok(())
}
