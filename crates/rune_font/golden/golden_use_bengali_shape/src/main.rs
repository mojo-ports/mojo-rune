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

fn make_stage_sub(inputs: &[(u16, u16)]) -> Vec<u8> {
    let mut out = Vec::new();
    pu16(&mut out, 2);
    pu16(&mut out, (6 + inputs.len() * 2) as u16);
    pu16(&mut out, inputs.len() as u16);
    for &(_, output) in inputs { pu16(&mut out, output); }
    pu16(&mut out, 1);
    pu16(&mut out, inputs.len() as u16);
    for &(input, _) in inputs { pu16(&mut out, input); }
    out
}

fn make_staged_gsub() -> Vec<u8> {
    let tags = [*b"abvf", *b"abvs", *b"blwf", *b"fina", *b"half", *b"init", *b"isol", *b"locl", *b"medi", *b"pref", *b"rphf"];
    let feature_lookup = [3u16, 10, 4, 9, 5, 7, 6, 0, 8, 2, 1];
    let lookup_pairs: [Vec<(u16, u16)>; 11] = [
        vec![(1, 2)], vec![(2, 3)], vec![(3, 4)], vec![(4, 5)], vec![(5, 6)],
        vec![(6, 7)], vec![(7, 14)], vec![(7, 8)], vec![(7, 9)], vec![(7, 10)],
        vec![(8, 11), (9, 12), (10, 13), (14, 15)],
    ];
    let mut script = Vec::new();
    pu16(&mut script, 1); script.extend_from_slice(b"bng3"); pu16(&mut script, 8);
    pu16(&mut script, 4); pu16(&mut script, 0);
    pu16(&mut script, 0); pu16(&mut script, 0xFFFF); pu16(&mut script, tags.len() as u16);
    for index in 0..tags.len() { pu16(&mut script, index as u16); }

    let mut feature = Vec::new();
    pu16(&mut feature, tags.len() as u16);
    let feature_data_start = 2 + tags.len() * 6;
    for (index, tag) in tags.iter().enumerate() {
        feature.extend_from_slice(tag);
        pu16(&mut feature, (feature_data_start + index * 6) as u16);
    }
    for lookup in feature_lookup { pu16(&mut feature, 0); pu16(&mut feature, 1); pu16(&mut feature, lookup); }

    let lookup_tables: Vec<Vec<u8>> = lookup_pairs.iter().map(|pairs| {
        let mut lookup = Vec::new();
        pu16(&mut lookup, 1); pu16(&mut lookup, 0); pu16(&mut lookup, 1); pu16(&mut lookup, 8);
        lookup.extend_from_slice(&make_stage_sub(pairs));
        lookup
    }).collect();
    let mut lookup_list = Vec::new();
    pu16(&mut lookup_list, lookup_tables.len() as u16);
    let mut offset = 2 + lookup_tables.len() * 2;
    for lookup in &lookup_tables { pu16(&mut lookup_list, offset as u16); offset += lookup.len(); }
    for lookup in &lookup_tables { lookup_list.extend_from_slice(lookup); }

    let mut out = Vec::new();
    pu16(&mut out, 1); pu16(&mut out, 0); pu16(&mut out, 10);
    pu16(&mut out, (10 + script.len()) as u16);
    pu16(&mut out, (10 + script.len() + feature.len()) as u16);
    out.extend_from_slice(&script); out.extend_from_slice(&feature); out.extend_from_slice(&lookup_list);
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

fn make_staged_font() -> Vec<u8> {
    let mut head = vec![0u8; 54];
    head[18..20].copy_from_slice(&1000u16.to_be_bytes());
    let mut hhea = vec![0u8; 36]; hhea[34..36].copy_from_slice(&16u16.to_be_bytes());
    let mut maxp = Vec::new(); pu32(&mut maxp, 0x0001_0000); pu16(&mut maxp, 16);
    let mut hmtx = Vec::new();
    for _ in 0..16 { pu16(&mut hmtx, 500); pi16(&mut hmtx, 0); }
    let mut sub = Vec::new();
    pu16(&mut sub, 12); pu16(&mut sub, 0); pu32(&mut sub, 28); pu32(&mut sub, 0); pu32(&mut sub, 1);
    pu32(&mut sub, 0x0985); pu32(&mut sub, 0x0985); pu32(&mut sub, 1);
    let mut cmap = Vec::new(); pu16(&mut cmap, 0); pu16(&mut cmap, 1); pu16(&mut cmap, 3); pu16(&mut cmap, 10); pu32(&mut cmap, 12);
    cmap.extend_from_slice(&sub);
    let mut tables = vec![(*b"head", head), (*b"hhea", hhea), (*b"maxp", maxp), (*b"hmtx", hmtx), (*b"cmap", cmap), (*b"GSUB", make_staged_gsub())];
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
    let plan = ShapePlan::new(&font, Tag::new(*b"bng3"), None, Direction::Ltr, &[], &[]).unwrap();
    let mut buffer = ShapeBuffer::new();
    for (case, text) in ["অা", "অ", "া", "াঅ"].iter().enumerate() {
        plan.shape(&font, text, &[], &mut buffer).unwrap();
        print!("{} ", case);
        for glyph in buffer.glyphs() { print!("{}:{} ", glyph.gid.0, glyph.cluster); }
        println!("|");
    }
    let staged_bytes = make_staged_font();
    let staged_font = FontRef::from_data(&staged_bytes).unwrap();
    let staged_plan = ShapePlan::new(&staged_font, Tag::new(*b"bng3"), None, Direction::Ltr, &[], &[]).unwrap();
    print!("schedule ");
    for (index, _value, mask, _feat_mask, flags) in staged_plan.gsub_plan_entries() {
        print!("{}:{}:{} ", index, flags >> 1, mask);
    }
    println!("|");
    for (case, text) in ["অ", "অঅঅ"].iter().enumerate() {
        staged_plan.shape(&staged_font, text, &[], &mut buffer).unwrap();
        print!("stage{} ", case);
        for glyph in buffer.glyphs() { print!("{}:{} ", glyph.gid.0, glyph.cluster); }
        println!("|");
    }
}
