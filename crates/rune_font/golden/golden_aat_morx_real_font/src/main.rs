use rune_font::{Direction, FeatureSetting, FontRef, ShapeBuffer, ShapePlan, Tag};
use std::env;
use std::fs;

fn main() {
    let args: Vec<String> = env::args().collect();
    let path = args.get(1).expect("font path");
    let script = args.get(2).expect("four-byte script tag");
    let feature_tag = args.get(3).expect("feature tag or -");
    let feature_value: u32 = args.get(4).expect("feature value").parse().expect("numeric feature value");
    let bytes = fs::read(path).expect("read font");
    let font = FontRef::from_data(&bytes).expect("parse face 0");
    let script_bytes: [u8; 4] = script.as_bytes().try_into().expect("four-byte script tag");
    let tag = Tag::new(script_bytes);
    let features = if feature_tag == "-" {
        Vec::new()
    } else {
        let feature_bytes: [u8; 4] = feature_tag.as_bytes().try_into().expect("four-byte feature tag");
        vec![FeatureSetting::new(Tag::new(feature_bytes), feature_value)]
    };
    let plan = ShapePlan::new(&font, tag, None, Direction::LeftToRight, &features, &[])
        .expect("compile Rust ShapePlan");
    let mut buffer = ShapeBuffer::new();
    let mut texts = Vec::new();
    for spec in args.iter().skip(5) {
        if let Some(path) = spec.strip_prefix('@') {
            let corpus = fs::read_to_string(path).expect("read corpus");
            texts.extend(corpus.lines().map(str::to_owned));
        } else {
            texts.push(spec.clone());
        }
    }
    for text in &texts {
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
