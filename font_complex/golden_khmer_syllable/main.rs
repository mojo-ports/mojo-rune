use std::io::{self, BufWriter, Write};

const MAX_SYLLABLE_LEN: usize = 256;

#[derive(Clone, Copy)]
struct GlyphInfo {
    codepoint: char,
}

include!(concat!(env!("KHMER_ORACLE_DIR"), "/khmer_syllable.rs"));

fn print_scan(out: &mut impl Write, chars: &[GlyphInfo], start: usize) -> io::Result<()> {
    let (end, cluster) = scan_syllable(chars, start);
    writeln!(out, "{end} {}", u8::from(cluster))
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    for cp in (0x177f..0x1800).chain([0xa0, 0x200c, 0x200d, 0x25cc]) {
        let ch = char::from_u32(cp).unwrap();
        writeln!(
            out,
            "{} {}",
            categorize(ch) as u8,
            u8::from(is_split_matra(ch))
        )?;
    }
    let reps = [
        'a', 'ក', 'ឣ', '្', '\u{200c}', '\u{200d}', '\u{a0}', '\u{25cc}', 'រ', 'ិ', 'ុ', 'េ', 'ា', '៉',
        'ំ', 'ះ',
    ];
    for a in reps {
        for b in reps {
            for c in reps {
                for d in reps {
                    let chars = [a, b, c, d].map(|codepoint| GlyphInfo { codepoint });
                    print_scan(&mut out, &chars, 0)?;
                }
            }
        }
    }
    let longer = [
        'ក', '៉', '្', 'រ', 'ំ', 'េ', 'ុ', '\u{200d}', 'ិ', 'ា', '្', 'ក', 'ះ',
    ];
    let chars = longer.map(|codepoint| GlyphInfo { codepoint });
    for start in 0..=chars.len() + 1 {
        print_scan(&mut out, &chars, start)?;
    }
    let mut chars = vec![GlyphInfo { codepoint: 'ះ' }; 520];
    chars[0].codepoint = 'ក';
    for start in [0, 1, 255, 256, 257, 519, 520, 521] {
        print_scan(&mut out, &chars, start)?;
    }
    Ok(())
}
