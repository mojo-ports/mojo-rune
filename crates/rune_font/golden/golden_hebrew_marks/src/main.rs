use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy)]
struct GlyphInfo {
    codepoint: char,
    cluster: u32,
    id: usize,
}

struct FontError;

fn try_reserve<T>(vec: &mut Vec<T>, additional: usize) -> Result<(), FontError> {
    vec.try_reserve(additional).map_err(|_| FontError)
}

include!(concat!(env!("HEBREW_MARK_ORACLE_DIR"), "/hebrew_marks.rs"));

fn test(out: &mut impl Write, cps: &[u32], mode: usize) -> io::Result<()> {
    let mut glyphs = cps
        .iter()
        .enumerate()
        .map(|(index, &cp)| GlyphInfo {
            codepoint: char::from_u32(cp).unwrap(),
            cluster: match mode {
                0 => index as u32,
                1 => (cps.len() - index / 2) as u32,
                _ => ((index + 1) / 3) as u32,
            },
            id: index,
        })
        .collect::<Vec<_>>();
    let mut scratch = vec![GlyphInfo {
        codepoint: 'x',
        cluster: 7,
        id: 9,
    }];
    assert!(reorder_marks(&mut glyphs, &mut scratch).is_ok());
    for slot in glyphs {
        write!(out, "{}:{} ", slot.id, slot.cluster)?;
    }
    for slot in scratch {
        write!(out, "s{}:{} ", slot.id, slot.cluster)?;
    }
    writeln!(out, ".")
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let alphabet = [
        0x05d0, 0x05b7, 0x05b8, 0x05b0, 0x05b4, 0x05bd, 0x05a3, 0x05bc, 0x05c1,
    ];
    for a in alphabet {
        for b in alphabet {
            for c in alphabet {
                for d in alphabet {
                    for mode in 0..3 {
                        test(&mut out, &[a, b, c, d], mode)?;
                    }
                }
            }
        }
    }
    for length in [0, 1, 31, 32, 33, 64, 257] {
        let ascending = [
            0x05c1, 0x05bc, 0x05b7, 0x05b8, 0x05b0, 0x05b4, 0x05bd, 0x05a3,
        ];
        for pattern in 0..4 {
            let cps = (0..length + 2)
                .map(|i| {
                    if i == 0 || i == length + 1 || pattern == 3 && i % 35 == 0 {
                        return 0x05d0;
                    }
                    match pattern {
                        0 => ascending[(i - 1) * ascending.len() / length],
                        1 => ascending[(length - i) * ascending.len() / length],
                        _ => ascending[(i * 5) % ascending.len()],
                    }
                })
                .collect::<Vec<_>>();
            for mode in 0..3 {
                test(&mut out, &cps, mode)?;
            }
        }
    }
    Ok(())
}
