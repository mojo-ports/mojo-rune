use rune_font::{FontRef, GlyphId};
use std::env;
use std::fs;

#[derive(Clone, Copy)]
struct GlyphInfo {
    codepoint: char,
    cluster: u32,
    gid: GlyphId,
}

#[derive(Debug)]
struct FontError;

fn try_reserve<T>(vec: &mut Vec<T>, additional: usize) -> Result<(), FontError> {
    vec.try_reserve(additional).map_err(|_| FontError)
}

include!(concat!(env!("HEBREW_MARK_ORACLE_DIR"), "/hebrew_marks.rs"));

fn main() {
    let path = env::args().nth(1).expect("New Peninim font path");
    let bytes = fs::read(path).expect("read New Peninim face");
    let font = FontRef::from_data(&bytes).expect("parse New Peninim face 0");
    let cmap = font.cmap().expect("parse cmap");
    let chars = ['ב', '\u{05B0}', '\u{05BC}'];
    let clusters = [0, 2, 4];
    let mut glyphs = chars
        .iter()
        .zip(clusters)
        .map(|(&codepoint, cluster)| GlyphInfo {
            codepoint,
            cluster,
            gid: cmap.map(codepoint).expect("all fixture scalars are covered"),
        })
        .collect::<Vec<_>>();
    let mut scratch = Vec::new();
    reorder_marks(&mut glyphs, &mut scratch).expect("reorder Hebrew marks");
    for glyph in glyphs {
        println!("{},{}", glyph.gid.0, glyph.cluster);
    }
}
