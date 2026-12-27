use rune_font::aat::Feat;
use std::io::{self, BufRead};

fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?;
        let (hex, query) = line.split_once('|').unwrap();
        let bytes: Vec<u8> = hex.as_bytes().chunks_exact(2).map(|pair| {
            u8::from_str_radix(std::str::from_utf8(pair).unwrap(), 16).unwrap()
        }).collect();
        let ids: Vec<u16> = query.split(',').map(|s| s.parse().unwrap()).collect();
        match Feat::parse(&bytes) {
            Ok(feat) => {
                print!("ok");
                for id in ids {
                    match feat.default_setting(id) {
                        Some(value) => print!(" {}:{}:{}", id, u8::from(feat.is_exclusive(id)), value),
                        None => print!(" {}:{}:-", id, u8::from(feat.is_exclusive(id))),
                    }
                }
                println!();
            }
            Err(rune_font::FontError::UnsupportedFormat) => println!("unsupported"),
            Err(_) => println!("invalid"),
        }
    }
    Ok(())
}
