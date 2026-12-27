use rune_font::use_category;
use std::io::{self, BufWriter, Write};

fn main() -> io::Result<()> {
    let mut stdout = BufWriter::new(io::stdout().lock());
    for start in (0..0x110000).step_by(256) {
        for cp in start..start + 256 {
            if let Some(ch) = char::from_u32(cp) {
                write!(stdout, "{:02x}", use_category(ch) as u8)?;
            }
        }
        writeln!(stdout)?;
    }
    Ok(())
}
