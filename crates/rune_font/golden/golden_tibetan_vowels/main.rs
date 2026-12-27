use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
struct GlyphId(u16);

impl GlyphId {
    const NOTDEF: Self = Self(0);
}

const COMPONENTS: [u32; 7] = [0x0f71, 0x0f72, 0x0f74, 0x0f80, 0x0f81, 0x0fb2, 0x0fb3];

struct Cmap<'a>(&'a [Option<GlyphId>; 7]);

impl Cmap<'_> {
    fn map(&self, ch: char) -> Option<GlyphId> {
        let index = COMPONENTS.iter().position(|&cp| cp == u32::from(ch))?;
        self.0[index]
    }
}

include!(concat!(
    env!("TIBETAN_ORACLE_DIR"),
    "/mapped_decomposition.rs"
));

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    for state in 0..3usize.pow(COMPONENTS.len() as u32) {
        let map = std::array::from_fn(|index| match state / 3usize.pow(index as u32) % 3 {
            0 => None,
            1 => Some(GlyphId::NOTDEF),
            _ => Some(GlyphId(COMPONENTS[index] as u16 + 1)),
        });
        let cmap = Cmap(&map);
        for cp in 0x0EFF..0x1001 {
            if let Some((chars, gids)) = mapped_decomposition(&cmap, char::from_u32(cp).unwrap()) {
                for (&ch, gid) in chars.iter().zip(gids) {
                    write!(out, "{}:{} ", u32::from(ch), gid.0)?;
                }
            }
            writeln!(out, ".")?;
        }
    }
    Ok(())
}
