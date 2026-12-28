use rune_font::{Direction, FontRef, ShapeBuffer, ShapePlan, Tag};

fn pu16(out: &mut Vec<u8>, value: u16) { out.extend_from_slice(&value.to_be_bytes()); }
fn pi16(out: &mut Vec<u8>, value: i16) { out.extend_from_slice(&value.to_be_bytes()); }
fn pu32(out: &mut Vec<u8>, value: u32) { out.extend_from_slice(&value.to_be_bytes()); }

fn make_gsub() -> Vec<u8> {
    let mut script = Vec::new();
    pu16(&mut script, 1); script.extend_from_slice(b"deva"); pu16(&mut script, 8);
    pu16(&mut script, 4); pu16(&mut script, 0);
    pu16(&mut script, 0); pu16(&mut script, 0xFFFF); pu16(&mut script, 2); pu16(&mut script, 0); pu16(&mut script, 1);
    let mut feature = Vec::new();
    pu16(&mut feature, 2);
    feature.extend_from_slice(b"pref"); pu16(&mut feature, 14);
    feature.extend_from_slice(b"rlig"); pu16(&mut feature, 20);
    pu16(&mut feature, 0); pu16(&mut feature, 1); pu16(&mut feature, 0);
    pu16(&mut feature, 0); pu16(&mut feature, 1); pu16(&mut feature, 1);
    let mut lookups = Vec::new();
    pu16(&mut lookups, 2); pu16(&mut lookups, 6); pu16(&mut lookups, 28);
    for (input, output) in [(2u16, 4u16), (1, 3)] {
        pu16(&mut lookups, 1); pu16(&mut lookups, 0); pu16(&mut lookups, 1); pu16(&mut lookups, 8);
        pu16(&mut lookups, 2); pu16(&mut lookups, 8); pu16(&mut lookups, 1); pu16(&mut lookups, output);
        pu16(&mut lookups, 1); pu16(&mut lookups, 1); pu16(&mut lookups, input);
    }
    let mut out = Vec::new();
    pu16(&mut out, 1); pu16(&mut out, 0); pu16(&mut out, 10); pu16(&mut out, 32); pu16(&mut out, 58);
    out.extend_from_slice(&script); out.extend_from_slice(&feature); out.extend_from_slice(&lookups);
    out
}

fn make_font() -> Vec<u8> {
    let mut head = vec![0u8; 54]; head[18..20].copy_from_slice(&1000u16.to_be_bytes());
    let mut hhea = vec![0u8; 36]; hhea[34..36].copy_from_slice(&4u16.to_be_bytes());
    let mut maxp = Vec::new(); pu32(&mut maxp, 0x0001_0000); pu16(&mut maxp, 4);
    let mut hmtx = Vec::new();
    for _ in 0..4 { pu16(&mut hmtx, 500); pi16(&mut hmtx, 0); }
    let mut sub = Vec::new();
    pu16(&mut sub, 12); pu16(&mut sub, 0); pu32(&mut sub, 40); pu32(&mut sub, 0); pu32(&mut sub, 2);
    pu32(&mut sub, 0x0915); pu32(&mut sub, 0x0915); pu32(&mut sub, 1);
    pu32(&mut sub, 0x093F); pu32(&mut sub, 0x093F); pu32(&mut sub, 2);
    let mut cmap = Vec::new(); pu16(&mut cmap, 0); pu16(&mut cmap, 1); pu16(&mut cmap, 3); pu16(&mut cmap, 10); pu32(&mut cmap, 12);
    cmap.extend_from_slice(&sub);
    let mut tables = vec![(*b"head", head), (*b"hhea", hhea), (*b"maxp", maxp), (*b"hmtx", hmtx), (*b"cmap", cmap), (*b"GSUB", make_gsub())];
    tables.sort_by_key(|(tag, _)| *tag);
    let mut out = Vec::new(); pu32(&mut out, 0x0001_0000); pu16(&mut out, tables.len() as u16);
    for _ in 0..3 { pu16(&mut out, 0); }
    let mut offset = 12 + tables.len() * 16;
    for (tag, data) in &tables { out.extend_from_slice(tag); pu32(&mut out, 0); pu32(&mut out, offset as u32); pu32(&mut out, data.len() as u32); offset += (data.len() + 3) & !3; }
    for (_, data) in &tables { out.extend_from_slice(data); while out.len() % 4 != 0 { out.push(0); } }
    out
}

fn main() {
    let bytes = make_font();
    let font = FontRef::from_data(&bytes).unwrap();
    let plan = ShapePlan::new(&font, Tag::new(*b"deva"), None, Direction::LeftToRight, &[], &[]).unwrap();
    print!("schedule ");
    for (index, _value, mask, _feat_mask, flags) in plan.gsub_plan_entries() {
        print!("{}:{}:{} ", index, flags >> 1, mask);
    }
    println!("|");
    let mut buffer = ShapeBuffer::new();
    plan.shape(&font, "कि", &[], &mut buffer).unwrap();
    print!("shape ");
    for glyph in buffer.glyphs() { print!("{}:{} ", glyph.gid.0, glyph.cluster); }
    println!("|");
}
