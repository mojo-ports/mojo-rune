use rune_font::aat::Kerx;
use std::io::{self, BufRead};

fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let hex = line?;
        let bytes: Vec<u8> = hex.as_bytes().chunks_exact(2).map(|pair| {
            u8::from_str_radix(std::str::from_utf8(pair).unwrap(), 16).unwrap()
        }).collect();
        match Kerx::parse(&bytes) {
            Ok(table) => println!("ok {} {}", table.version(), table.subtable_count()),
            Err(rune_font::FontError::UnsupportedFormat) => println!("unsupported"),
            Err(_) => println!("invalid"),
        }
    }
    Ok(())
}
