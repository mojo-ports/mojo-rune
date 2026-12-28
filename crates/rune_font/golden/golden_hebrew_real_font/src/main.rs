use rune_font::{Direction, FontRef, ShapeBuffer, ShapePlan, Tag};
use std::env;
use std::fs;

fn main() {
    let args: Vec<String> = env::args().collect();
    let font_path = args.get(1).expect("font path");
    let corpus_path = args.get(2).expect("corpus path");
    let bytes = fs::read(font_path).expect("read font");
    let font = FontRef::from_data(&bytes).expect("parse face 0");
    let plan = ShapePlan::new(
        &font,
        Tag::new(*b"hebr"),
        None,
        Direction::RightToLeft,
        &[],
        &[],
    )
    .expect("compile Rust ShapePlan");
    let mut buffer = ShapeBuffer::new();
    let corpus = fs::read_to_string(corpus_path).expect("read corpus");
    for text in corpus.lines() {
        println!("text={text}");
        plan.shape(&font, text, &[], &mut buffer).expect("shape Rust text");
        for glyph in buffer.glyphs() {
            println!(
                "{},{},{},{},{},{}",
                glyph.gid.0,
                glyph.cluster,
                glyph.x_advance.to_bits(),
                glyph.y_advance.to_bits(),
                glyph.x_offset.to_bits(),
                glyph.y_offset.to_bits(),
            );
        }
    }
}
