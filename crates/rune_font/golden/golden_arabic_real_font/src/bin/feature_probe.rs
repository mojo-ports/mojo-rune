use rune_font::{Direction, FeatureSetting, FontRef, ShapeBuffer, ShapePlan, Tag};
use std::env;
use std::fs;
use std::io::{self, Write};

fn write_case(out: &mut impl Write, font: &FontRef<'_>, text: &str, feature: Option<&[u8; 4]>) -> io::Result<()> {
    let settings = feature.map(|tag| [FeatureSetting::off(Tag::new(*tag))]);
    let plan = ShapePlan::new(
        font,
        Tag::new(*b"arab"),
        None,
        Direction::RightToLeft,
        settings.as_ref().map_or(&[], |values| values.as_slice()),
        &[],
    ).expect("compile probe ShapePlan");
    let mut buffer = ShapeBuffer::new();
    plan.shape(font, text, &[], &mut buffer).expect("shape probe text");
    let name = feature.map_or("base", |tag| std::str::from_utf8(tag).unwrap());
    write!(out, "{name}|")?;
    for glyph in buffer.glyphs() {
        write!(
            out,
            "{}:{}:{}:{}:{}:{};",
            glyph.gid.0,
            glyph.cluster,
            glyph.x_advance.to_bits(),
            glyph.y_advance.to_bits(),
            glyph.x_offset.to_bits(),
            glyph.y_offset.to_bits(),
        )?;
    }
    writeln!(out)
}

fn main() -> io::Result<()> {
    let args: Vec<String> = env::args().collect();
    let bytes = fs::read(args.get(1).expect("font path")).expect("read font");
    let font = FontRef::from_data(&bytes).expect("parse font face");
    let text = args.get(2).expect("probe text");
    let cmap = font.cmap().expect("parse cmap");
    let mut out = io::BufWriter::new(io::stdout().lock());
    write!(out, "cmap|")?;
    for ch in text.chars() {
        let gid = cmap.map(ch).map_or(0, |glyph| glyph.0);
        write!(out, "{}:{};", ch as u32, gid)?;
    }
    writeln!(out)?;
    write_case(&mut out, &font, text, None)?;
    for tag in [b"isol", b"fina", b"medi", b"init", b"rlig", b"rclt", b"calt", b"liga", b"clig", b"mark", b"mkmk"] {
        write_case(&mut out, &font, text, Some(&tag))?;
    }
    Ok(())
}
