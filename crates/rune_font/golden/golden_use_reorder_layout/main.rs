use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy)]
struct GlyphInfo {
    gid: u16,
    cluster: u32,
    codepoint: char,
    lig_id: u16,
    lig_comp: u8,
    syllable: u8,
    indic_cat: u8,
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
#[derive(Debug)] enum FontError { ExpansionLimitExceeded }
fn try_reserve<T>(values: &mut Vec<T>, count: usize) -> Result<(), FontError> {
    values.try_reserve(count).map_err(|_| FontError::ExpansionLimitExceeded)
}
include!(env!("USE_REORDER_SOURCE"));
include!(env!("USE_MERGE_RANGE_SOURCE"));

fn main() -> io::Result<()> {
    let mut glyphs = vec![
        GlyphInfo { gid: 1, cluster: 10, codepoint: 'a', lig_id: 0, lig_comp: 0, syllable: 0x13, indic_cat: 1 },
        GlyphInfo { gid: 2, cluster: 7, codepoint: 'b', lig_id: 0, lig_comp: 0, syllable: 0x13, indic_cat: 22 },
    ];
    let len = glyphs.len();
    reorder_syllable(&mut glyphs, &mut Vec::new(), 0, len).unwrap();
    let mut out = BufWriter::new(io::stdout().lock());
    for glyph in glyphs { writeln!(out, "{}:{}:{} ", glyph.gid, glyph.cluster, glyph.codepoint as u32)?; }
    Ok(())
}
