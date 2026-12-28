use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy)]
struct GlyphInfo {
    id: usize,
    cluster: u32,
    indic_cat: u8,
    lig_id: u16,
    lig_comp: u8,
    syllable: u8,
}

mod cat {
    pub const H: u8 = 12;
    pub const HVM: u8 = 53;
    pub const IS: u8 = 44;
    pub const R: u8 = 18;
    pub const V_PRE: u8 = 22;
    pub const VM_PRE: u8 = 23;
    pub const F_ABV: u8 = 24;
    pub const F_BLW: u8 = 25;
    pub const F_PST: u8 = 26;
    pub const FM_ABV: u8 = 45;
    pub const FM_BLW: u8 = 46;
    pub const FM_PST: u8 = 47;
    pub const M_ABV: u8 = 27;
    pub const M_BLW: u8 = 28;
    pub const M_PST: u8 = 29;
    pub const M_PRE: u8 = 30;
    pub const V_ABV: u8 = 33;
    pub const V_BLW: u8 = 34;
    pub const V_PST: u8 = 35;
    pub const VM_ABV: u8 = 37;
    pub const VM_BLW: u8 = 38;
    pub const VM_PST: u8 = 39;
}

mod SyllableType {
    pub const ViramaTerminatedCluster: u8 = 1;
    pub const SakotTerminatedCluster: u8 = 2;
    pub const StandardCluster: u8 = 3;
    pub const SymbolCluster: u8 = 6;
    pub const BrokenCluster: u8 = 8;
}

const INSERTION_SORT_LIMIT: usize = 32;

#[derive(Debug)]
enum FontError { ExpansionLimitExceeded }

fn try_reserve<T>(values: &mut Vec<T>, count: usize) -> Result<(), FontError> {
    values.try_reserve(count).map_err(|_| FontError::ExpansionLimitExceeded)
}

include!(env!("USE_REORDER_SOURCE"));
include!(env!("USE_MERGE_RANGE_SOURCE"));

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    for length in [2usize, 3, 8, 31, 32, 33, 40, 64, 91] {
        for pattern in 0..3usize {
            let mut state = 0x58311u32.wrapping_add(length as u32 * 29).wrapping_add(pattern as u32 * 313);
            let mut glyphs = Vec::with_capacity(length);
            for i in 0..length {
                state = state.wrapping_mul(1664525).wrapping_add(1013904223);
                let mut category = ((state >> 24) % 10) as u8;
                if category == 0 { category = 22; }
                else if category == 1 { category = 23; }
                else if category == 2 { category = 12; }
                else if category == 3 { category = 18; }
                else if category == 4 { category = 24; }
                let lig_id = ((state >> 5) & 1) as u16;
                let lig_comp = ((state >> 7) & 1) as u8;
                let mut cluster = (state >> 11) % (length as u32 + 11);
                if pattern == 1 { cluster = (length - i / 3) as u32; }
                else if pattern == 2 { cluster = (i / 2) as u32; }
                if pattern == 2 && i == 0 { category = 18; }
                if pattern == 1 && i % 11 == 6 { category = 12; }
                glyphs.push(GlyphInfo { id: i, cluster, indic_cat: category, lig_id, lig_comp, syllable: 3 });
            }
            reorder_syllable(&mut glyphs, &mut Vec::new(), 0, length).unwrap();
            for glyph in glyphs { write!(out, "{}:{} ", glyph.id, glyph.cluster)?; }
            writeln!(out, "|")?;
        }
    }
    Ok(())
}
