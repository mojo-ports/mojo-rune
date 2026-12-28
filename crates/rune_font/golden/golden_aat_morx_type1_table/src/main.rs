use std::io::{self, BufRead};

#[derive(Clone, Copy, Default)]
struct GlyphInfo { gid: u16, substituted: bool }
fn be16(d: &[u8], o: usize) -> Option<u16> { Some(u16::from_be_bytes(d.get(o..o + 2)?.try_into().ok()?)) }
fn be32(d: &[u8], o: usize) -> Option<u32> { Some(u32::from_be_bytes(d.get(o..o + 4)?.try_into().ok()?)) }
fn lookup8(d: &[u8], gid: u16) -> Option<u16> {
    if be16(d, 0)? != 8 { return None; }
    let first = be16(d, 2)?;
    let count = be16(d, 4)?;
    let index = gid.checked_sub(first)?;
    if index >= count { return None; }
    be16(d, 6 + usize::from(index) * 2)
}
fn class_of(d: &[u8], classes: u32, gid: u16) -> u16 {
    if gid == 0xffff { return 2; }
    lookup8(d, gid).filter(|c| u32::from(*c) < classes).unwrap_or(1)
}
fn lookup_subst(tables: &[u8], index: u16, gid: u16) -> Option<u16> {
    let off = be32(tables, usize::from(index).checked_mul(4)?)? as usize;
    lookup8(tables.get(off..)?, gid)
}
fn body_valid(body: &[u8]) -> bool {
    body.len() >= 20 && be32(body, 0).is_some_and(|n| n > 0 && n <= 65536)
        && be32(body, 4).is_some_and(|x| x as usize <= body.len())
        && be32(body, 8).is_some_and(|x| x as usize <= body.len())
        && be32(body, 12).is_some_and(|x| x as usize <= body.len())
        && be32(body, 16).is_some_and(|x| x as usize <= body.len())
}

// Mirrors upstream `apply_contextual` and `lookup_subst_table` for these format-8 lookups.
fn apply(body: &[u8], glyphs: &mut Vec<GlyphInfo>, budget: &mut u32) {
    if !body_valid(body) { return; }
    let classes = be32(body, 0).unwrap();
    let class_off = be32(body, 4).unwrap() as usize;
    let state_off = be32(body, 8).unwrap() as usize;
    let entry_off = be32(body, 12).unwrap() as usize;
    let subst_off = be32(body, 16).unwrap() as usize;
    let tables = &body[subst_off..];
    let mut state = 0u16;
    let mut index = 0usize;
    let mut mark: Option<usize> = None;
    let mut eot_steps = 0u8;
    while *budget > 0 {
        *budget -= 1;
        let is_eot = index >= glyphs.len();
        let class = if is_eot { 0 } else { class_of(&body[class_off..], classes, glyphs[index].gid) };
        let Some(cell) = state_off.checked_add((usize::from(state) * classes as usize + usize::from(class)) * 2) else { break; };
        let Some(entry_index) = be16(body, cell).map(usize::from) else { break; };
        let Some(off) = entry_off.checked_add(entry_index * 8) else { break; };
        let (Some(next_state), Some(flags), Some(mark_index), Some(current_index)) =
            (be16(body, off), be16(body, off + 2), be16(body, off + 4), be16(body, off + 6)) else { break; };
        if mark_index != 0xffff {
            if let Some(m) = mark.filter(|m| *m < glyphs.len()) {
                if let Some(gid) = lookup_subst(tables, mark_index, glyphs[m].gid) {
                    glyphs[m].gid = gid; glyphs[m].substituted = true;
                }
            }
        }
        if current_index != 0xffff && !is_eot {
            if let Some(gid) = lookup_subst(tables, current_index, glyphs[index].gid) {
                glyphs[index].gid = gid; glyphs[index].substituted = true;
            }
        }
        if flags & 0x8000 != 0 && !is_eot { mark = Some(index); }
        let dont_advance = flags & 0x4000 != 0;
        if is_eot {
            if !dont_advance || next_state == state || eot_steps >= 8 { break; }
            eot_steps += 1;
        } else if !dont_advance { index += 1; }
        state = next_state;
    }
}

fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?;
        let mut p = line.split('|');
        let data = p.next().unwrap().as_bytes().chunks_exact(2).map(|x| u8::from_str_radix(std::str::from_utf8(x).unwrap(), 16).unwrap()).collect::<Vec<_>>();
        let budget0: u32 = p.next().unwrap().parse().unwrap();
        let id_text = p.next().unwrap();
        let ids = id_text.split(',').filter(|s| !s.is_empty() && *s != "-").map(|s| s.parse::<u16>().unwrap()).collect::<Vec<_>>();
        let mut glyphs = ids.into_iter().map(|gid| GlyphInfo { gid, substituted: false }).collect::<Vec<_>>();
        let mut budget = budget0;
        let mut supported = false;
        if !glyphs.is_empty() && budget > 0 && data.len() >= 8 && be16(&data, 0) == Some(2) && be32(&data, 4) == Some(1) {
            let chain_len = be32(&data, 12).unwrap_or(0) as usize;
            if chain_len >= 28 && 8 + chain_len <= data.len() {
                let chain = &data[8..8 + chain_len];
                let default_flags = be32(chain, 0).unwrap_or(0);
                if be32(chain, 8) == Some(0) && be32(chain, 12) == Some(1) {
                    let sub_len = be32(chain, 16).unwrap_or(0) as usize;
                    let coverage = be32(chain, 20).unwrap_or(0);
                    let flags = be32(chain, 24).unwrap_or(0);
                    let skip_vertical = coverage & 0x80000000 != 0 && coverage & 0x20000000 == 0;
                    if sub_len >= 32 && 16 + sub_len <= chain.len() && coverage & 0xff == 1
                        && !skip_vertical && coverage & 0x40000000 == 0 && flags & default_flags != 0
                        && body_valid(&chain[28..16 + sub_len]) {
                        supported = true;
                        apply(&chain[28..16 + sub_len], &mut glyphs, &mut budget);
                    }
                }
            }
        }
        glyphs.retain(|g| g.gid != 0xffff);
        println!("{}|{}|{}|{}", u8::from(supported), budget,
            glyphs.iter().map(|g| g.gid.to_string()).collect::<Vec<_>>().join(","),
            glyphs.iter().map(|g| u8::from(g.substituted).to_string()).collect::<Vec<_>>().join(","));
    }
    Ok(())
}
