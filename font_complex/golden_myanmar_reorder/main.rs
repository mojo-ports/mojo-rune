use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy)]
struct GlyphInfo {
    syllable: u8,
    indic_cat: u8,
    indic_pos: u8,
    cluster: u32,
    id: usize,
}

struct FontError;

fn try_reserve<T>(vec: &mut Vec<T>, additional: usize) -> Result<(), FontError> {
    vec.try_reserve(additional).map_err(|_| FontError)
}

include!(concat!(
    env!("MYANMAR_REORDER_ORACLE_DIR"),
    "/myanmar_reorder.rs"
));

fn test(out: &mut impl Write, categories: &[u8], mode: usize) -> io::Result<()> {
    let mut glyphs: Vec<_> = categories
        .iter()
        .enumerate()
        .map(|(id, &category)| GlyphInfo {
            syllable: if mode == 2 && id >= 2 { 2 } else { 1 },
            indic_cat: if mode == 2 && id < 2 {
                category | 0x80
            } else {
                category
            },
            indic_pos: 4,
            cluster: if mode == 1 {
                (categories.len() - id / 2) as u32
            } else {
                id as u32
            },
            id,
        })
        .collect();
    let mut scratch = vec![GlyphInfo {
        syllable: 0,
        indic_cat: 0,
        indic_pos: 2,
        cluster: 33,
        id: 999,
    }];
    assert!(reorder(&mut glyphs, &mut scratch).is_ok());
    for slot in glyphs {
        write!(out, "{}:{}:{} ", slot.id, slot.cluster, slot.indic_pos)?;
    }
    for slot in scratch {
        write!(out, "s{}:{}:{} ", slot.id, slot.cluster, slot.indic_pos)?;
    }
    writeln!(out, ".")
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let cats = [0, 1, 4, 8, 11, 13, 14, 16, 18, 23];
    for a in cats {
        for b in cats {
            for c in cats {
                for d in cats {
                    for mode in 0..3 {
                        test(&mut out, &[a, b, c, d], mode)?;
                    }
                }
            }
        }
    }
    test(&mut out, &[], 0)?;
    for len in [31, 32, 33, 64, 256] {
        for pattern in 0..3 {
            let categories = (0..len)
                .map(|i| {
                    let sequence: &[u8] = match pattern {
                        0 => &[11, 16, 4, 1, 14, 23, 23, 14, 23, 18, 13, 8, 13, 0],
                        1 => &[14, 23, 14, 23, 0, 1, 13],
                        _ => &[1, 0, 0, 0],
                    };
                    sequence[i % sequence.len()]
                })
                .collect::<Vec<_>>();
            test(&mut out, &categories, 1)?;
        }
    }
    Ok(())
}
