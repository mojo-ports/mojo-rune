use rune_font::{Direction, FontRef, ShapeBuffer, ShapePlan, Tag};
use std::env;
use std::fs;

fn main() {
    let path = env::args().nth(1).expect("isolated Geeza Pro font path");
    let bytes = fs::read(path).expect("read isolated Geeza Pro");
    let font = FontRef::from_data(&bytes).expect("parse isolated Geeza Pro face");
    let plan = ShapePlan::new(&font, Tag::new(*b"arab"), None, Direction::RightToLeft, &[], &[])
        .expect("compile isolated morx type-1 plan");
    let mut buffer = ShapeBuffer::new();
    plan.shape(&font, "طريق", &[], &mut buffer).expect("shape isolated case");
    // ShapePlan returns RTL visual order; reverse here so it matches the
    // logical input order used by the direct type-1 executor fixture.
    for glyph in buffer.glyphs().iter().rev() {
        println!("{}:{}", glyph.gid.0, glyph.cluster);
    }
}
