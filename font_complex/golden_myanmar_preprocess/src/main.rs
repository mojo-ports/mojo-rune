use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy)]
struct GlyphInfo {
    codepoint: char,
    cluster: u32,
    id: usize,
    syllable: u8,
    indic_cat: u8,
    indic_pos: u8,
}

struct FontError;

fn try_reserve<T>(vec: &mut Vec<T>, additional: usize) -> Result<(), FontError> {
    vec.try_reserve(additional).map_err(|_| FontError)
}

include!(concat!(
    env!("MYANMAR_PREPROCESS_ORACLE_DIR"),
    "/myanmar_preprocess.rs"
));

fn test(out: &mut impl Write, chars: &[u32], mode: usize) -> io::Result<()> {
    let mut glyphs: Vec<_> = chars
        .iter()
        .enumerate()
        .map(|(id, &cp)| GlyphInfo {
            codepoint: char::from_u32(cp).unwrap(),
            cluster: match mode {
                0 => id,
                1 => chars.len() - id / 2,
                _ => (id + 1) / 3,
            } as u32,
            id,
            syllable: 41,
            indic_cat: 93,
            indic_pos: 12,
        })
        .collect();
    let mut scratch = vec![GlyphInfo {
        codepoint: 'x',
        cluster: 88,
        id: 999,
        syllable: 0,
        indic_cat: 0,
        indic_pos: 0,
    }];
    assert!(preprocess(&mut glyphs, &mut scratch).is_ok());
    for glyph in glyphs {
        write!(
            out,
            "{}:{}:{}:{}:{} ",
            glyph.id, glyph.cluster, glyph.syllable, glyph.indic_cat, glyph.indic_pos
        )?;
    }
    for glyph in scratch {
        write!(out, "s{}:{} ", glyph.id, glyph.cluster)?;
    }
    writeln!(out, ".")
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let reps = [
        0x61, 0x1000, 0x1021, 0x1037, 0x1039, 0x200c, 0x200d, 0x1038, 0x1032, 0x1040, 0x25cc,
        0x1004, 0x102d, 0x102f, 0x1031, 0x102b, 0x103a, 0x103e, 0x103c, 0x103d, 0x103b, 0x1060,
        0x1063, 0xfe00,
    ];
    for a in reps {
        for b in reps {
            for c in reps {
                for mode in 0..3 {
                    test(&mut out, &[a, b, c], mode)?;
                }
            }
        }
    }
    test(&mut out, &[], 0)?;
    let kinzi = [
        0x1004, 0x103a, 0x1039, 0x1000, 0xfe00, 0x103c, 0x1031, 0x1037, 0x103a, 0x200c,
    ];
    test(&mut out, &kinzi, 1)?;
    for len in [31, 32, 33, 520] {
        let marks = (0..len)
            .map(|i| if i % 2 == 0 { 0x103a } else { 0x1037 })
            .collect::<Vec<_>>();
        test(&mut out, &marks, 1)?;
    }
    test(&mut out, &[0x61; 520], 0)?;
    test(&mut out, &[0x1038; 520], 2)
}
