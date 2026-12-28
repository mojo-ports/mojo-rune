use std::io::{self, Write};

#[derive(Clone, Copy)]
struct GlyphId(u16);

struct Cmap<'a>(std::marker::PhantomData<&'a ()>);
impl Cmap<'_> {
    fn map(&self, ch: char) -> Option<GlyphId> {
        let cp = ch as u32;
        matches!(cp, 0x1107 | 0x1165 | 0x11BB | 0xBC98).then_some(GlyphId(cp as u16))
    }
}

#[derive(Clone, Copy)]
struct GlyphInfo {
    codepoint: char,
    gid: GlyphId,
    cluster: u32,
    mask: u32,
    source: usize,
    x_advance: f32,
}

#[derive(Debug)]
struct FontError;
impl FontError {
    #[allow(non_upper_case_globals)]
    const ExpansionLimitExceeded: Self = Self;
}
fn try_reserve<T>(vec: &mut Vec<T>, additional: usize) -> Result<(), FontError> {
    vec.try_reserve(additional).map_err(|_| FontError)
}

include!(concat!(env!("HANGUL_PREPROCESS_ORACLE_DIR"), "/hangul_preprocess.rs"));

fn main() -> io::Result<()> {
    let cps = [0x1107, 0x1165, 0x11BB];
    let mut glyphs: Vec<_> = cps
        .iter()
        .enumerate()
        .map(|(source, &cp)| GlyphInfo {
            codepoint: char::from_u32(cp).unwrap(),
            gid: GlyphId(100 + source as u16),
            cluster: source as u32 * 3,
            mask: 1 << source,
            source,
            x_advance: 40.0 + source as f32,
        })
        .collect();
    let mut scratch = Vec::new();
    preprocess(&Cmap(std::marker::PhantomData), &mut glyphs, &mut scratch, 3).unwrap();
    let slot = glyphs[0];
    writeln!(
        io::stdout().lock(),
        "{}:{}:{}:{}",
        slot.codepoint as u32,
        slot.gid.0,
        slot.cluster,
        slot.mask
    )
}
