use rune_font::{Direction, Feature, FontRef, ShapeOptions, ShapePlan, ShaperData, Tag, UnicodeBuffer};
use std::{env, fs};

fn main() {
    let args: Vec<String> = env::args().collect();
    let path = args.get(1).expect("font path");
    let case: usize = args.get(2).expect("case index").parse().expect("numeric case index");
    let bytes = fs::read(path).expect("read font");
    let font = FontRef::from_data(&bytes).expect("parse face 0");
    let data = ShaperData::new(&font);
    let shaper = data.shaper(&font).build();
    let mut features = Vec::new();
    match case {
        0 => features.push(Feature::with_range(Tag::new(*b"liga"), 0, 0, 4)),
        1 => features.push(Feature::with_range(Tag::new(*b"liga"), 0, 7, 12)),
        2 => features.push(Feature::with_range(Tag::new(*b"liga"), 0, 2, 4)),
        3 => features.push(Feature::with_range(Tag::new(*b"dlig"), 1, 0, 6)),
        // Apple Chancery's tnum selector is feat-exclusive.
        4 => features.push(Feature::with_range(Tag::new(*b"tnum"), 1, 0, 6)),
        // Last matching range wins for one tag; distinct tags may overlap.
        5 => {
            features.push(Feature::with_range(Tag::new(*b"liga"), 0, 0, 6));
            features.push(Feature::with_range(Tag::new(*b"liga"), 1, 2, 4));
        }
        6 => {
            features.push(Feature::with_range(Tag::new(*b"liga"), 0, 0, 6));
            features.push(Feature::with_range(Tag::new(*b"dlig"), 1, 2, 5));
        }
        _ => panic!("unknown ranged AAT case: {case}"),
    }
    let plan = ShapePlan::for_shaper(&shaper, Direction::LeftToRight, Some(Tag::new(*b"latn")), None, &features)
        .expect("compile ranged ShapePlan");
    let mut buffer = UnicodeBuffer::new();
    buffer.set_direction(Direction::LeftToRight);
    buffer.set_script(Tag::new(*b"latn"));
    buffer.push_str("office office");
    let glyphs = shaper.shape(
        buffer,
        ShapeOptions::new().plan(Some(&plan)).features(&features),
    );
    for (info, pos) in glyphs.glyph_infos().iter().zip(glyphs.glyph_positions()) {
        println!(
            "{},{},{},{},{},{}",
            info.glyph_id,
            info.cluster,
            pos.x_advance,
            pos.y_advance,
            pos.x_offset,
            pos.y_offset,
        );
    }
}
