use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy)]
struct GlyphInfo { codepoint: char, indic_cat: u8, indic_pos: u8, syllable: u8 }

struct GeneralCategory(bool);
impl GeneralCategory { fn is_mark(self) -> bool { self.0 } }
mod rune_unicode {
    use super::GeneralCategory;
    pub fn general_category(ch: char) -> GeneralCategory {
        GeneralCategory(matches!(ch as u32, 0x0300..=0x036F | 0x1AB0..=0x1AFF | 0x1DC0..=0x1DFF))
    }
}
mod ot {
    pub mod complex { pub const MAX_SYLLABLE_LEN: usize = 256; }
    pub mod layout {
        #[derive(Clone, Copy)]
        pub struct GlyphInfo { pub codepoint: char, pub indic_cat: u8, pub indic_pos: u8, pub syllable: u8 }
    }
}
mod use_shaper {
    pub mod table {
        pub mod cat {
            pub const O:u8=0; pub const B:u8=1; pub const N:u8=4; pub const GB:u8=5; pub const CGJ:u8=6;
            pub const SUB:u8=11; pub const H:u8=12; pub const HN:u8=13; pub const ZWNJ:u8=14; pub const R:u8=18;
            pub const V_PRE:u8=22; pub const VM_PRE:u8=23; pub const F_ABV:u8=24; pub const F_BLW:u8=25; pub const F_PST:u8=26;
            pub const M_ABV:u8=27; pub const M_BLW:u8=28; pub const M_PST:u8=29; pub const M_PRE:u8=30;
            pub const CM_ABV:u8=31; pub const CM_BLW:u8=32; pub const V_ABV:u8=33; pub const V_BLW:u8=34; pub const V_PST:u8=35;
            pub const VM_ABV:u8=37; pub const VM_BLW:u8=38; pub const VM_PST:u8=39; pub const SM_ABV:u8=41; pub const SM_BLW:u8=42;
            pub const CS:u8=43; pub const IS:u8=44; pub const FM_ABV:u8=45; pub const FM_BLW:u8=46; pub const FM_PST:u8=47;
            pub const SK:u8=48; pub const G:u8=49; pub const J:u8=50; pub const SB:u8=51; pub const SE:u8=52; pub const HVM:u8=53;
            pub const HM:u8=54; pub const HR:u8=55; pub const RK:u8=56;
        }
    }
    pub mod syllable {
        use crate::ot::complex::MAX_SYLLABLE_LEN;
        use crate::ot::layout::GlyphInfo;
        use crate::rune_unicode;
        use super::table::cat;
        include!(env!("USE_SYLLABLE_SOURCE"));
        pub fn scan(glyphs: &mut [crate::ot::layout::GlyphInfo]) -> bool { find_syllables(glyphs) }
    }
}

fn emit(out: &mut impl Write, categories: &[u8], mode: usize) -> io::Result<()> {
    let mut glyphs = categories.iter().enumerate().map(|(i, &category)| {
        let codepoint = if mode == 1 && i % 3 == 1 { '\u{0301}' }
            else if mode == 2 && i % 5 == 4 { '\u{200d}' } else { '\u{0915}' };
        ot::layout::GlyphInfo { codepoint, indic_cat: category, indic_pos: 0, syllable: 0 }
    }).collect::<Vec<_>>();
    let broken = use_shaper::syllable::scan(&mut glyphs);
    for category in categories { write!(out, "{},", category)?; }
    write!(out, " ")?;
    write!(out, "{} ", u8::from(broken))?;
    for g in glyphs { write!(out, "{}:{} ", g.syllable, g.indic_pos)?; }
    writeln!(out, "|")
}

fn main() -> io::Result<()> {
    let categories: [u8; 44] = [0,1,4,5,6,11,12,13,14,16,18,22,23,24,25,26,27,28,29,30,31,32,33,34,35,37,38,39,41,42,43,44,45,46,47,48,49,50,51,52,53,54,55,56];
    let mut out = BufWriter::new(io::stdout().lock());
    emit(&mut out, &[], 0)?;
    for &category in &categories {
        emit(&mut out, &[category], 0)?;
        for &next in &categories { emit(&mut out, &[category, next], 1)?; }
    }
    for length in [3usize,8,31,32,33,64,255,256,257,600] {
        for mode in 0..3 {
            let seq = (0..length).map(|i| {
                let mut category = categories[(i * 7 + mode * 13 + length) % categories.len()];
                if mode == 1 && i % 5 == 0 { category = 6; }
                else if mode == 2 && i % 7 == 0 { category = 14; }
                category
            }).collect::<Vec<_>>();
            emit(&mut out, &seq, mode)?;
        }
    }
    Ok(())
}
