use rune_font::{Direction, FontRef, ShapeBuffer, ShapePlan, Tag};

fn pu16(out: &mut Vec<u8>, value: u16) { out.extend_from_slice(&value.to_be_bytes()); }
fn pi16(out: &mut Vec<u8>, value: i16) { out.extend_from_slice(&value.to_be_bytes()); }
fn pu32(out: &mut Vec<u8>, value: u32) { out.extend_from_slice(&value.to_be_bytes()); }

fn single_sub(pairs: &[(u16, u16)]) -> Vec<u8> {
    let mut out = Vec::new();
    pu16(&mut out, 2); pu16(&mut out, (6 + pairs.len() * 2) as u16); pu16(&mut out, pairs.len() as u16);
    for &(_, output) in pairs { pu16(&mut out, output); }
    pu16(&mut out, 1); pu16(&mut out, pairs.len() as u16);
    for &(input, _) in pairs { pu16(&mut out, input); }
    out
}

fn make_gsub() -> Vec<u8> {
    let mut script = Vec::new();
    pu16(&mut script, 1); script.extend_from_slice(b"adlm"); pu16(&mut script, 8);
    pu16(&mut script, 4); pu16(&mut script, 0);
    pu16(&mut script, 0); pu16(&mut script, 0xFFFF); pu16(&mut script, 6);
    for index in 0..6 { pu16(&mut script, index); }

    let tags = [*b"calt", *b"fina", *b"init", *b"isol", *b"medi", *b"rlig"];
    let feature_lookup = [5u16, 3, 1, 0, 2, 4];
    let mut feature = Vec::new(); pu16(&mut feature, 6);
    for (index, tag) in tags.iter().enumerate() { feature.extend_from_slice(tag); pu16(&mut feature, (38 + index * 6) as u16); }
    for lookup in feature_lookup { pu16(&mut feature, 0); pu16(&mut feature, 1); pu16(&mut feature, lookup); }

    let lookup_pairs: [Vec<(u16, u16)>; 6] = [
        vec![(1, 2)], vec![(1, 3)], vec![(1, 4)], vec![(1, 5)],
        vec![(2, 6), (3, 7), (4, 8), (5, 9)],
        vec![(6, 10), (7, 11), (8, 12), (9, 13)],
    ];
    let lookups: Vec<Vec<u8>> = lookup_pairs.iter().map(|pairs| {
        let mut lookup = Vec::new();
        pu16(&mut lookup, 1); pu16(&mut lookup, 0); pu16(&mut lookup, 1); pu16(&mut lookup, 8);
        lookup.extend_from_slice(&single_sub(pairs)); lookup
    }).collect();
    let mut lookup_list = Vec::new(); pu16(&mut lookup_list, 6);
    let mut offset = 14;
    for lookup in &lookups { pu16(&mut lookup_list, offset); offset += lookup.len() as u16; }
    for lookup in &lookups { lookup_list.extend_from_slice(lookup); }

    let mut out = Vec::new();
    pu16(&mut out, 1); pu16(&mut out, 0); pu16(&mut out, 10);
    pu16(&mut out, (10 + script.len()) as u16); pu16(&mut out, (10 + script.len() + feature.len()) as u16);
    out.extend_from_slice(&script); out.extend_from_slice(&feature); out.extend_from_slice(&lookup_list);
    out
}

fn make_font() -> Vec<u8> {
    let mut head = vec![0u8; 54]; head[18..20].copy_from_slice(&1000u16.to_be_bytes());
    let mut hhea = vec![0u8; 36]; hhea[34..36].copy_from_slice(&14u16.to_be_bytes());
    let mut maxp = Vec::new(); pu32(&mut maxp, 0x0001_0000); pu16(&mut maxp, 14);
    let mut hmtx = Vec::new(); for _ in 0..14 { pu16(&mut hmtx, 500); pi16(&mut hmtx, 0); }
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
    for (tag, data) in &tables { out.extend_from_slice(tag); pu32(&mut out, 0); pu32(&mut out, offset as u32); pu32(&mut out, data.len() as u32); offset += (data.len() + 3) & !3; }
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
    for (case, text) in ["ب", "بب", "ببب"].iter().enumerate() {
        plan.shape(&font, text, &[], &mut buffer).unwrap();
        print!("case{} ", case);
        for glyph in buffer.glyphs() { print!("{}:{} ", glyph.gid.0, glyph.cluster); }
        println!("|");
    }
}
