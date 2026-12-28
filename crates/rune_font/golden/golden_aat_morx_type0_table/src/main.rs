use std::io::{self, BufRead};

#[derive(Clone, Copy, Default)]
struct GlyphInfo { gid: u16 }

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

fn entry(body: &[u8], state: u16, class: u16) -> Option<(u16, u16)> {
    let n = be32(body, 0)? as usize;
    if usize::from(class) >= n { return None; }
    let state_base = be32(body, 8)? as usize;
    let entries_base = be32(body, 12)? as usize;
    let cell = usize::from(state).checked_mul(n)?.checked_add(usize::from(class))?;
    let index = usize::from(be16(body, state_base.checked_add(cell.checked_mul(2)?)?)?);
    let off = entries_base.checked_add(index.checked_mul(4)?)?;
    Some((be16(body, off)?, be16(body, off + 2)?))
}

fn rearrange(glyphs: &mut [GlyphInfo], start: usize, end: usize, verb: usize) {
    let (l, r, rev_l, rev_r) = match verb {
        0 => (0,0,false,false), 1 => (1,0,false,false), 2 => (0,1,false,false), 3 => (1,1,false,false),
        4 => (2,0,false,false), 5 => (2,0,true,false), 6 => (0,2,false,false), 7 => (0,2,false,true),
        8 => (1,2,false,false), 9 => (1,2,false,true), 10 => (2,1,false,false), 11 => (2,1,true,false),
        12 => (2,2,false,false), 13 => (2,2,true,false), 14 => (2,2,false,true), 15 => (2,2,true,true), _ => return,
    };
    let len = end - start;
    if len < l + r || len > 64 || (l == 0 && r == 0) { return; }
    let old = glyphs[start..end].to_vec();
    let mut out = Vec::with_capacity(len);
    let mut right = old[len-r..].to_vec();
    if rev_r { right.reverse(); }
    out.extend(right);
    out.extend_from_slice(&old[l..len-r]);
    let mut left = old[..l].to_vec();
    if rev_l { left.reverse(); }
    out.extend(left);
    glyphs[start..end].copy_from_slice(&out);
}

// Mirrors upstream `apply_rearrangement` and `rearrange_span` over the bounded STX fixture.
fn apply(body: &[u8], glyphs: &mut Vec<GlyphInfo>, budget: &mut u32) {
    if body.len() < 16 { return; }
    let Some(classes) = be32(body, 0) else { return; };
    let Some(class_off) = be32(body, 4).map(|x| x as usize) else { return; };
    let Some(state_off) = be32(body, 8).map(|x| x as usize) else { return; };
    let Some(entry_off) = be32(body, 12).map(|x| x as usize) else { return; };
    let mut state = 0u16;
    let mut idx = 0usize;
    let mut start = None;
    let mut end = None;
    let mut eot_steps = 0u8;
    while *budget > 0 {
        *budget -= 1;
        let is_eot = idx >= glyphs.len();
        let class = if is_eot { 0 } else { class_of(&body[class_off..], classes, glyphs[idx].gid) };
        let Some(cell) = state_off.checked_add((usize::from(state) * classes as usize + usize::from(class)) * 2) else { break; };
        let Some(entry_index) = be16(body, cell).map(usize::from) else { break; };
        let Some(raw) = entry_off.checked_add(entry_index * 4) else { break; };
        let (Some(new_state), Some(flags)) = (be16(body, raw), be16(body, raw + 2)) else { break; };
        if flags & 0x8000 != 0 && !is_eot { start = Some(idx); }
        if flags & 0x2000 != 0 { end = Some(if is_eot { glyphs.len() } else { idx + 1 }); }
        let verb = usize::from(flags & 0x000f);
        if verb != 0 {
            if let (Some(s), Some(e)) = (start, end) {
                if s < e && e <= glyphs.len() { rearrange(glyphs, s, e, verb); }
            }
        }
        let dont_advance = flags & 0x4000 != 0;
        if is_eot {
            if !dont_advance || new_state == state || eot_steps >= 8 { break; }
            eot_steps += 1;
        } else if !dont_advance { idx += 1; }
        state = new_state;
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
        let mut glyphs = ids.into_iter().map(|gid| GlyphInfo { gid }).collect::<Vec<_>>();
        let mut budget = budget0;
        let mut supported = false;
        if !glyphs.is_empty() && budget > 0 && data.len() >= 8 && be16(&data, 0) == Some(2) && be32(&data, 4) == Some(1) {
            let chain_len = be32(&data, 12).unwrap_or(0) as usize;
            if chain_len >= 28 && 8 + chain_len <= data.len() {
                let chain = &data[8..8 + chain_len];
                if be32(chain, 8) == Some(0) && be32(chain, 12) == Some(1) {
                    let sub_len = be32(chain, 16).unwrap_or(0) as usize;
                    let coverage = be32(chain, 20).unwrap_or(0);
                    let flags = be32(chain, 24).unwrap_or(0);
                    if sub_len >= 28 && 16 + sub_len <= chain.len() && coverage & 0xff == 0
                        && coverage & 0x80000000 == 0 && flags & be32(chain, 0).unwrap_or(0) != 0
                        && body_valid(&chain[28..16 + sub_len]) {
                        supported = true;
                        apply(&chain[28..16 + sub_len], &mut glyphs, &mut budget);
                    }
                }
            }
        }
        println!("{}|{}|{}", u8::from(supported), budget, glyphs.iter().map(|g| g.gid.to_string()).collect::<Vec<_>>().join(","));
    }
    Ok(())
}

fn body_valid(body: &[u8]) -> bool {
    if body.len() < 16 { return false; }
    let Some(n) = be32(body, 0) else { return false; };
    n != 0 && n <= 65536 && be32(body, 4).is_some_and(|x| x as usize <= body.len())
        && be32(body, 8).is_some_and(|x| x as usize <= body.len())
        && be32(body, 12).is_some_and(|x| x as usize <= body.len())
}
