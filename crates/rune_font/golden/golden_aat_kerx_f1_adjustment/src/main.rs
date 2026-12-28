use std::io::{self, BufRead};
struct GlyphInfo { attach_type: u8, attach_chain: i32, x_advance: f32, x_offset: f32, y_offset: f32 }
fn apply_value(glyph: &mut GlyphInfo, value: i32, cross_stream: bool) {
    if cross_stream {
        if value == i16::MIN as i32 {
            glyph.attach_type = 0;
            glyph.attach_chain = 0;
            glyph.y_offset = 0.0;
        } else if glyph.attach_type != 0 {
            glyph.y_offset += value as f32;
        }
    } else {
        glyph.x_advance += value as f32;
        glyph.x_offset += value as f32;
    }
}
fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?; let mut p = line.split('|');
        let value: i32 = p.next().unwrap().parse().unwrap(); let cross = p.next().unwrap() == "1";
        let attach_type: u8 = p.next().unwrap().parse().unwrap(); let chain: i32 = p.next().unwrap().parse().unwrap();
        let adv: i32 = p.next().unwrap().parse().unwrap(); let x: i32 = p.next().unwrap().parse().unwrap(); let y: i32 = p.next().unwrap().parse().unwrap();
        let mut glyph = GlyphInfo { attach_type, attach_chain: chain, x_advance: adv as f32, x_offset: x as f32, y_offset: y as f32 };
        apply_value(&mut glyph, value, cross);
        println!("{}:{}:{}:{}:{}", glyph.attach_type, glyph.attach_chain, glyph.x_advance as i32, glyph.x_offset as i32, glyph.y_offset as i32);
    }
    Ok(())
}
