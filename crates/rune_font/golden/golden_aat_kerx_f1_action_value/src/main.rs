use std::io::{self, BufRead};
fn i16_at(d: &[u8], o: usize) -> Option<i16> { Some(i16::from_be_bytes(d.get(o..o.checked_add(2)?)?.try_into().ok()?)) }
fn decode_action(values: &[u8], action_index: u16, tuple_count: u32) -> Option<(i32, bool, u64)> {
    let mut ai = action_index as usize;
    let stride = (tuple_count.max(1)) as usize;
    let raw = ai.checked_mul(2).and_then(|o| i16_at(values, o))?;
    ai = ai.checked_add(stride)?;
    Some(((raw & !1) as i32, (raw & 1) != 0, ai as u64))
}
fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?; let mut p = line.split('|'); let hex = p.next().unwrap(); let index: u16 = p.next().unwrap().parse().unwrap(); let tuples: u32 = p.next().unwrap().parse().unwrap();
        let data: Vec<u8> = hex.as_bytes().chunks_exact(2).map(|b| u8::from_str_radix(std::str::from_utf8(b).unwrap(), 16).unwrap()).collect();
        match decode_action(&data, index, tuples) { Some((v,last,next)) => println!("{v}:{:}:{next}", u8::from(last)), None => println!("-") }
    }
    Ok(())
}
