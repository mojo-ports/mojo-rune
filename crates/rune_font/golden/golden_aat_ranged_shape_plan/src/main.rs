use rune_font::{
    BufferClusterLevel, Direction, Feature, FontRef, ShapeOptions, ShaperData, Tag, UnicodeBuffer,
};

fn pu16(out: &mut Vec<u8>, value: u16) { out.extend_from_slice(&value.to_be_bytes()); }
fn pi16(out: &mut Vec<u8>, value: i16) { out.extend_from_slice(&value.to_be_bytes()); }
fn pu32(out: &mut Vec<u8>, value: u32) { out.extend_from_slice(&value.to_be_bytes()); }

fn type4_subtable(flags: u32, replacement: u16) -> Vec<u8> {
    let mut body = Vec::new(); pu16(&mut body, 8); pu16(&mut body, 1); pu16(&mut body, 1); pu16(&mut body, replacement);
    let mut sub = Vec::new(); pu32(&mut sub, (12 + body.len()) as u32); pu32(&mut sub, 0x2000_0004); pu32(&mut sub, flags);
    sub.extend_from_slice(&body); sub
}

fn make_feat() -> Vec<u8> {
    let mut out = Vec::new();
    pu32(&mut out, 0x0001_0000); pu16(&mut out, 1); pu16(&mut out, 0); pu32(&mut out, 0);
    pu16(&mut out, 6); pu16(&mut out, 0); pu32(&mut out, 24); pu16(&mut out, 0x8000); pu16(&mut out, 0);
    out
}

fn make_morx() -> Vec<u8> {
    let mut chain = Vec::new();
    pu32(&mut chain, 1); pu32(&mut chain, 80); pu32(&mut chain, 2); pu32(&mut chain, 2);
    pu16(&mut chain, 6); pu16(&mut chain, 0); pu32(&mut chain, 2); pu32(&mut chain, 0xffff_fffd);
    pu16(&mut chain, 6); pu16(&mut chain, 1); pu32(&mut chain, 4); pu32(&mut chain, 0xffff_fffb);
    chain.extend_from_slice(&type4_subtable(2, 2)); chain.extend_from_slice(&type4_subtable(4, 3));
    let mut out = Vec::new(); pu16(&mut out, 2); pu16(&mut out, 0); pu32(&mut out, 1); out.extend_from_slice(&chain); out
}

fn make_font() -> Vec<u8> {
    let mut head = vec![0u8; 54]; head[18..20].copy_from_slice(&1000u16.to_be_bytes());
    let mut hhea = vec![0u8; 36]; hhea[34..36].copy_from_slice(&4u16.to_be_bytes());
    let mut maxp = Vec::new(); pu32(&mut maxp, 0x0001_0000); pu16(&mut maxp, 4);
    let mut hmtx = Vec::new();
    for _ in 0..4 { pu16(&mut hmtx, 500); pi16(&mut hmtx, 0); }
    let mut sub = Vec::new(); pu16(&mut sub, 12); pu16(&mut sub, 0); pu32(&mut sub, 40); pu32(&mut sub, 0); pu32(&mut sub, 2);
    for cp in [0x61u32, 0x62] { pu32(&mut sub, cp); pu32(&mut sub, cp); pu32(&mut sub, 1); }
    let mut cmap = Vec::new(); pu16(&mut cmap, 0); pu16(&mut cmap, 1); pu16(&mut cmap, 3); pu16(&mut cmap, 10); pu32(&mut cmap, 12); cmap.extend_from_slice(&sub);
    let mut tables = vec![(*b"head", head), (*b"hhea", hhea), (*b"maxp", maxp), (*b"hmtx", hmtx), (*b"cmap", cmap), (*b"feat", make_feat()), (*b"morx", make_morx())];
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
    let data = ShaperData::new(&font);
    let shaper = data.shaper(&font).build();
    let features = [
        Feature::with_range(Tag::new(*b"tnum"), 1, 0, 1),
        Feature::with_range(Tag::new(*b"pnum"), 1, 1, 2),
    ];
    let mut buffer = UnicodeBuffer::new();
    buffer.set_script(Tag::new(*b"latn"));
    buffer.set_direction(Direction::Ltr);
    buffer.set_cluster_level(BufferClusterLevel::MonotoneCharacters);
    buffer.add('a', 0); buffer.add('b', 1);
    let shaped = shaper.shape(buffer, ShapeOptions::new().features(&features));
    for glyph in shaped.glyph_infos() { print!("{}:{} ", glyph.glyph_id, glyph.cluster); }
    println!();
}
