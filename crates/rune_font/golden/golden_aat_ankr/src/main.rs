use rune_font::{aat::Ankr, GlyphId};
use std::io::{self, BufRead};

fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?;
        let (hex, query) = line.split_once('|').unwrap();
        let bytes: Vec<u8> = hex.as_bytes().chunks_exact(2).map(|pair| {
            u8::from_str_radix(std::str::from_utf8(pair).unwrap(), 16).unwrap()
        }).collect();
        let (gid, point) = query.split_once(',').unwrap();
        let gid: u16 = gid.parse().unwrap();
        let point: u16 = point.parse().unwrap();
        match Ankr::parse(&bytes) {
            Ok(table) => match table.anchor(GlyphId(gid), point) {
                Some((x, y)) => println!("{} {}", x, y),
                None => println!("-"),
            },
            Err(rune_font::FontError::UnsupportedFormat) => println!("unsupported"),
            Err(_) => println!("invalid"),
        }
    }
    Ok(())
}
