use rune_font::{Direction, FontRef, ShapePlan, Tag};

fn pu16(out: &mut Vec<u8>, value: u16) { out.extend_from_slice(&value.to_be_bytes()); }
fn pi16(out: &mut Vec<u8>, value: i16) { out.extend_from_slice(&value.to_be_bytes()); }
fn pu32(out: &mut Vec<u8>, value: u32) { out.extend_from_slice(&value.to_be_bytes()); }

fn make_gsub() -> Vec<u8> {
    let mut out = Vec::new();
    pu16(&mut out, 1); pu16(&mut out, 0); pu16(&mut out, 10); pu16(&mut out, 30); pu16(&mut out, 44);
    pu16(&mut out, 1); out.extend_from_slice(b"bng3"); pu16(&mut out, 8);
    pu16(&mut out, 4); pu16(&mut out, 0);
    pu16(&mut out, 0); pu16(&mut out, 0xffff); pu16(&mut out, 1); pu16(&mut out, 0);
    pu16(&mut out, 1); out.extend_from_slice(b"pref"); pu16(&mut out, 8);
    pu16(&mut out, 0); pu16(&mut out, 1); pu16(&mut out, 0);
    pu16(&mut out, 1); pu16(&mut out, 4);
    pu16(&mut out, 1); pu16(&mut out, 0); pu16(&mut out, 1); pu16(&mut out, 8);
    pu16(&mut out, 2); pu16(&mut out, 8); pu16(&mut out, 1); pu16(&mut out, 4);
    pu16(&mut out, 1); pu16(&mut out, 1); pu16(&mut out, 1);
    out
}

fn make_morx() -> Vec<u8> {
    let mut out = Vec::new();
    pu16(&mut out, 2); pu16(&mut out, 0); pu32(&mut out, 1);
    pu32(&mut out, 1); pu32(&mut out, 28); pu32(&mut out, 0); pu32(&mut out, 1);
    pu32(&mut out, 12); pu32(&mut out, 0x2000_0003); pu32(&mut out, 1);
    out
}

fn make_kerx() -> Vec<u8> {
    let mut out = Vec::new(); pu16(&mut out, 2); pu16(&mut out, 0); pu32(&mut out, 0); out
}

fn make_font(extra: Option<([u8; 4], Vec<u8>)>) -> Vec<u8> {
    let mut head = vec![0u8; 54]; head[18..20].copy_from_slice(&1000u16.to_be_bytes());
    let mut hhea = vec![0u8; 36]; hhea[34..36].copy_from_slice(&5u16.to_be_bytes());
    let mut maxp = Vec::new(); pu32(&mut maxp, 0x0001_0000); pu16(&mut maxp, 5);
    let mut hmtx = Vec::new();
    for advance in [0u16, 500, 500, 500, 500] { pu16(&mut hmtx, advance); pi16(&mut hmtx, 0); }
    let mut sub = Vec::new(); pu16(&mut sub, 12); pu16(&mut sub, 0); pu32(&mut sub, 52); pu32(&mut sub, 0); pu32(&mut sub, 3);
    for (cp, gid) in [(0x0985u32, 1u32), (0x09be, 2), (0x25cc, 3)] {
        pu32(&mut sub, cp); pu32(&mut sub, cp); pu32(&mut sub, gid);
    }
    let mut cmap = Vec::new(); pu16(&mut cmap, 0); pu16(&mut cmap, 1); pu16(&mut cmap, 3); pu16(&mut cmap, 10); pu32(&mut cmap, 12);
    cmap.extend_from_slice(&sub);
    let mut tables = vec![(*b"head", head), (*b"hhea", hhea), (*b"maxp", maxp), (*b"hmtx", hmtx), (*b"cmap", cmap), (*b"GSUB", make_gsub())];
    if let Some(extra) = extra { tables.push(extra); }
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

fn report(name: &str, bytes: &[u8]) {
    let font = FontRef::from_data(bytes).unwrap();
    let plan = ShapePlan::new(&font, Tag::new(*b"bng3"), None, Direction::Ltr, &[], &[]).unwrap();
    println!("{} {} {} {}", name, u8::from(plan.has_morx()), u8::from(plan.has_kerx()), plan.gsub_lookup_count());
}

fn main() {
    report("none", &make_font(None));
    report("morx", &make_font(Some((*b"morx", make_morx()))));
    report("kerx", &make_font(Some((*b"kerx", make_kerx()))));
}
