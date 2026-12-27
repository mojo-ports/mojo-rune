use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy)]
struct GlyphInfo {
    indic_cat: u8,
    cluster: u32,
    mask: u32,
    id: usize,
}

include!(concat!(
    env!("KHMER_REORDER_ORACLE_DIR"),
    "/khmer_reorder.rs"
));

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let categories = [0, 1, 3, 8, 11];
    for len in 0..=6 {
        for code in 0..5usize.pow(len) {
            for mode in 0..5 {
                let mut glyphs: Vec<_> = (0..len as usize)
                    .map(|id| GlyphInfo {
                        indic_cat: categories[code / 5usize.pow(id as u32) % 5],
                        cluster: match mode {
                            0 => id,
                            1 => 7 - id,
                            2 => id / 2,
                            3 => 7 - id / 3,
                            _ => id % 3,
                        } as u32,
                        mask: 1 << id,
                        id,
                    })
                    .collect();
                reorder_consonant_syllable(&mut glyphs);
                for glyph in glyphs {
                    write!(out, "{}:{}:{} ", glyph.id, glyph.cluster, glyph.mask)?;
                }
                writeln!(out, ".")?;
            }
        }
    }
    Ok(())
}
