use rune_font::{Direction, FontRef, ShapeBuffer, ShapePlan, Tag};

fn pu16(out: &mut Vec<u8>, value: u16) { out.extend_from_slice(&value.to_be_bytes()); }
fn pi16(out: &mut Vec<u8>, value: i16) { out.extend_from_slice(&value.to_be_bytes()); }
fn pu32(out: &mut Vec<u8>, value: u32) { out.extend_from_slice(&value.to_be_bytes()); }

fn single_sub(input_gid: u16, output_gid: u16) -> Vec<u8> {
    let mut out = Vec::new();
    pu16(&mut out, 2); pu16(&mut out, 8); pu16(&mut out, 1); pu16(&mut out, output_gid);
    pu16(&mut out, 1); pu16(&mut out, 1); pu16(&mut out, input_gid);
    out
}

fn make_gsub() -> Vec<u8> {
    let mut script = Vec::new();
    pu16(&mut script, 1); script.extend_from_slice(b"adlm"); pu16(&mut script, 8);
    pu16(&mut script, 4); pu16(&mut script, 0);
    pu16(&mut script, 0); pu16(&mut script, 0xFFFF); pu16(&mut script, 2); pu16(&mut script, 0); pu16(&mut script, 1);

    let mut feature = Vec::new();
    pu16(&mut feature, 2);
    feature.extend_from_slice(b"rtla"); pu16(&mut feature, 14);
    feature.extend_from_slice(b"rtlm"); pu16(&mut feature, 20);
    for index in [0u16, 1] { pu16(&mut feature, 0); pu16(&mut feature, 1); pu16(&mut feature, index); }

    let mut lookups = Vec::new();
    pu16(&mut lookups, 2); pu16(&mut lookups, 6); pu16(&mut lookups, 28);
    for (input, output) in [(1u16, 2u16), (2, 3)] {
        pu16(&mut lookups, 1); pu16(&mut lookups, 0); pu16(&mut lookups, 1); pu16(&mut lookups, 8);
        lookups.extend_from_slice(&single_sub(input, output));
    }

    let mut out = Vec::new();
    pu16(&mut out, 1); pu16(&mut out, 0); pu16(&mut out, 10);
    pu16(&mut out, (10 + script.len()) as u16);
    pu16(&mut out, (10 + script.len() + feature.len()) as u16);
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
    pu16(&mut sub, 12); pu16(&mut sub, 0); pu32(&mut sub, 28); pu32(&mut sub, 0); pu32(&mut sub, 1);
    pu32(&mut sub, 0x0628); pu32(&mut sub, 0x0628); pu32(&mut sub, 1);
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
    let plan = ShapePlan::new(&font, Tag::new(*b"adlm"), None, Direction::Rtl, &[], &[]).unwrap();
    print!("schedule ");
    for (index, _value, mask, _feat_mask, flags) in plan.gsub_plan_entries() {
        print!("{}:{}:{}:{} ", index, flags >> 1, mask, flags & 1);
    }
    println!("|");
    let mut buffer = ShapeBuffer::new();
    plan.shape(&font, "ب", &[], &mut buffer).unwrap();
    print!("shape ");
    for glyph in buffer.glyphs() { print!("{}:{} ", glyph.gid.0, glyph.cluster); }
    println!("|");
}
