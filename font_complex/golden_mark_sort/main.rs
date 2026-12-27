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

include!(concat!(env!("MARK_SORT_ORACLE_DIR"), "/mark_sort.rs"));

fn class_of(ch: char) -> u8 {
    ch as u8
}

fn make_slot(id: usize, category: usize, cluster: usize) -> GlyphInfo {
    GlyphInfo {
        codepoint: char::from_u32(category as u32).unwrap(),
        cluster: cluster as u32,
        id,
    }
}

fn test(out: &mut impl Write, mut glyphs: Vec<GlyphInfo>, merge: bool) -> io::Result<()> {
    let mut scratch = vec![make_slot(800, 0, 808)];
    assert!(sort_marks_by_class_with_merge(&mut glyphs, &mut scratch, class_of, merge).is_ok());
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
    for length in 0..=6 {
        for code in 0..4usize.pow(length) {
            for mode in 0..3 {
                let glyphs = (0..length as usize)
                    .map(|index| {
                        let category = [0, 1, 17, 255][code / 4usize.pow(index as u32) % 4];
                        let cluster = match mode {
                            0 => index,
                            1 => 7 - index / 2,
                            _ => (index + 1) / 2,
                        };
                        make_slot(index, category, cluster)
                    })
                    .collect::<Vec<_>>();
                test(&mut out, glyphs.clone(), false)?;
                test(&mut out, glyphs, true)?;
            }
        }
    }
    for length in [31, 32, 33, 64, 257, 512] {
        for pattern in 0..4 {
            let glyphs = (0..length + 4)
                .map(|index| {
                    let category =
                        if index < 2 || index >= length + 2 || pattern == 3 && index % 35 == 0 {
                            0
                        } else {
                            match pattern {
                                0 => 1 + (index - 2) * 254 / length,
                                1 => 255 - (index - 2) * 254 / length,
                                _ => 1 + (index * 17) % 255,
                            }
                        };
                    make_slot(index, category, (length + 4 - index) / 3)
                })
                .collect::<Vec<_>>();
            test(&mut out, glyphs.clone(), false)?;
            test(&mut out, glyphs, true)?;
        }
    }
    Ok(())
}
