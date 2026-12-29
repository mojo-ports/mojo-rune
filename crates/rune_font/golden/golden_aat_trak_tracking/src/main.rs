use rune_font::aat::Trak;
use std::io::{self, BufRead};

fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?;
        let (hex, size) = line.split_once('|').unwrap();
        let bytes: Vec<u8> = hex.as_bytes().chunks_exact(2).map(|pair| {
            u8::from_str_radix(std::str::from_utf8(pair).unwrap(), 16).unwrap()
        }).collect();
        let point_size: f32 = size.parse().unwrap();
        let result = Trak::parse(&bytes).map_or(0.0, |table| table.horizontal_tracking(point_size));
        println!("{:08x}", result.to_bits());
    }
    Ok(())
}
