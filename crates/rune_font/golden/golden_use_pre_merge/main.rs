use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy)]
struct GlyphInfo {
    indic_cat: u8,
    lig_comp: u8,
    cluster: u32,
}

#[inline]
const fn is_pre_use(g: GlyphInfo) -> bool {
    matches!(g.indic_cat, 22 | 23) && g.lig_comp == 0
}

include!(env!("USE_PRE_MERGE_SOURCE"));

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    for length in 2..80usize {
        for pattern in 0..3usize {
            let mut state = 0x1234567u32.wrapping_add(pattern as u32 * 991).wrapping_add(length as u32 * 17);
            let mut slots = Vec::with_capacity(length);
            for i in 0..length {
                state = state.wrapping_mul(1664525).wrapping_add(1013904223);
                let mut cat = ((state >> 24) % 6) as u8;
                if cat == 0 { cat = 22; } else if cat == 1 { cat = 23; }
                let lig_comp = if (state >> 8) & 3 != 0 { 0 } else { 1 };
                let mut cluster = (state >> 11) % (length as u32 + 5);
                if pattern == 1 { cluster = (length - i / 2) as u32; }
                else if pattern == 2 { cluster = (i / 3) as u32; }
                slots.push(GlyphInfo { indic_cat: cat, lig_comp, cluster });
            }
            let last_pre = (1..length).filter(|&i| is_pre_use(slots[i])).last().unwrap_or(length - 1);
            if !(1..length).any(|i| is_pre_use(slots[i])) {
                slots[last_pre].indic_cat = 22;
                slots[last_pre].lig_comp = 0;
            }
            merge_pre_segment_clusters(&mut slots, 0, last_pre);
            for glyph in slots { write!(out, "{} ", glyph.cluster)?; }
            writeln!(out, ".")?;
        }
    }
    Ok(())
}
