use rune_font::{Direction, FontRef, ShapeBuffer, ShapePlan, Tag};

fn pu16(out: &mut Vec<u8>, value: u16) { out.extend_from_slice(&value.to_be_bytes()); }
fn pi16(out: &mut Vec<u8>, value: i16) { out.extend_from_slice(&value.to_be_bytes()); }
fn pu32(out: &mut Vec<u8>, value: u32) { out.extend_from_slice(&value.to_be_bytes()); }

fn make_gsub() -> Vec<u8> {
    let mut out = Vec::new();
    pu16(&mut out, 1); pu16(&mut out, 0); pu16(&mut out, 10); pu16(&mut out, 30); pu16(&mut out, 44);
    pu16(&mut out, 1); out.extend_from_slice(b"bng3"); pu16(&mut out, 8);
    pu16(&mut out, 4); pu16(&mut out, 0);
    pu16(&mut out, 0); pu16(&mut out, 0xFFFF); pu16(&mut out, 1); pu16(&mut out, 0);
    pu16(&mut out, 1); out.extend_from_slice(b"pref"); pu16(&mut out, 8);
    pu16(&mut out, 0); pu16(&mut out, 1); pu16(&mut out, 0);
    pu16(&mut out, 1); pu16(&mut out, 4);
    pu16(&mut out, 1); pu16(&mut out, 0); pu16(&mut out, 1); pu16(&mut out, 8);
    pu16(&mut out, 2); pu16(&mut out, 8); pu16(&mut out, 1); pu16(&mut out, 4);
    pu16(&mut out, 1); pu16(&mut out, 1); pu16(&mut out, 1);
    out
}

fn make_font() -> Vec<u8> {
    let mut head = vec![0u8; 54];
    head[18..20].copy_from_slice(&1000u16.to_be_bytes());
    let mut hhea = vec![0u8; 36];
    hhea[34..36].copy_from_slice(&5u16.to_be_bytes());
    let mut maxp = Vec::new(); pu32(&mut maxp, 0x0001_0000); pu16(&mut maxp, 5);
    let mut hmtx = Vec::new();
    for advance in [0u16, 500, 500, 500, 500] { pu16(&mut hmtx, advance); pi16(&mut hmtx, 0); }
    let mut sub = Vec::new();
    pu16(&mut sub, 12); pu16(&mut sub, 0); pu32(&mut sub, 52); pu32(&mut sub, 0); pu32(&mut sub, 3);
    for (cp, gid) in [(0x0985u32, 1u32), (0x09BE, 2), (0x25CC, 3)] {
        pu32(&mut sub, cp); pu32(&mut sub, cp); pu32(&mut sub, gid);
    }
    let mut cmap = Vec::new(); pu16(&mut cmap, 0); pu16(&mut cmap, 1); pu16(&mut cmap, 3); pu16(&mut cmap, 10); pu32(&mut cmap, 12);
    cmap.extend_from_slice(&sub);
    let mut tables = vec![(*b"head", head), (*b"hhea", hhea), (*b"maxp", maxp), (*b"hmtx", hmtx), (*b"cmap", cmap), (*b"GSUB", make_gsub())];
    tables.sort_by_key(|(tag, _)| *tag);
    let mut out = Vec::new(); pu32(&mut out, 0x0001_0000); pu16(&mut out, tables.len() as u16);
    for _ in 0..3 { pu16(&mut out, 0); }
    let mut offset = 12 + tables.len() * 16;
    for (tag, data) in &tables {
        out.extend_from_slice(tag); pu32(&mut out, 0); pu32(&mut out, offset as u32); pu32(&mut out, data.len() as u32);
        offset += (data.len() + 3) & !3;
    }
    for (_, data) in &tables { out.extend_from_slice(data); while out.len() % 4 != 0 { out.push(0); } }
    out
}

fn main() {
    let bytes = make_font();
    let font = FontRef::from_data(&bytes).unwrap();
    let plan = ShapePlan::new(&font, Tag::new(*b"bng3"), None, Direction::Ltr, &[], &[]).unwrap();
    let mut buffer = ShapeBuffer::new();
    for (case, text) in ["অা", "অ", "া", "াঅ"].iter().enumerate() {
        plan.shape(&font, text, &[], &mut buffer).unwrap();
        print!("{} ", case);
        for glyph in buffer.glyphs() { print!("{}:{} ", glyph.gid.0, glyph.cluster); }
        println!("|");
    }
}
