use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy, PartialEq, Eq)]
struct GlyphId(u16);

impl GlyphId {
    const NOTDEF: Self = Self(0);
}

const COMPONENTS: [u32; 7] = [0x0f71, 0x0f72, 0x0f74, 0x0f80, 0x0f81, 0x0fb2, 0x0fb3];

struct Cmap<'a>(&'a usize);

impl Cmap<'_> {
    fn map(&self, ch: char) -> Option<GlyphId> {
        let index = COMPONENTS.iter().position(|&cp| cp == ch as u32)?;
        if self.0 & (1 << index) != 0 {
            Some(GlyphId(ch as u16 + 1))
        } else if index % 2 == 0 {
            Some(GlyphId::NOTDEF)
        } else {
            None
        }
    }
}

#[derive(Clone, Copy)]
struct GlyphInfo {
    gid: GlyphId,
    codepoint: char,
    cluster: u32,
    id: usize,
}

struct FontError;

impl FontError {
    #[allow(non_upper_case_globals)]
    const ExpansionLimitExceeded: Self = Self;
}

fn try_reserve<T>(vec: &mut Vec<T>, additional: usize) -> Result<(), FontError> {
    vec.try_reserve(additional).map_err(|_| FontError)
}

include!(concat!(
    env!("TIBETAN_PREPROCESS_ORACLE_DIR"),
    "/tibetan_preprocess.rs"
));

fn print_slots(out: &mut impl Write, slots: &[GlyphInfo]) -> io::Result<()> {
    for slot in slots {
        write!(
            out,
            "{}:{}:{}:{} ",
            slot.codepoint as u32, slot.gid.0, slot.cluster, slot.id
        )?;
    }
    write!(out, "|")
}

fn test(out: &mut impl Write, chars: &[u32], mode: usize, limit: usize) -> io::Result<()> {
    let mut glyphs: Vec<_> = chars
        .iter()
        .enumerate()
        .map(|(id, &cp)| GlyphInfo {
            gid: GlyphId(100 + id as u16),
            codepoint: char::from_u32(cp).unwrap(),
            cluster: if mode % 2 == 0 {
                id as u32
            } else {
                (chars.len() - id / 2) as u32
            },
            id,
        })
        .collect();
    let mut scratch = vec![GlyphInfo {
        gid: GlyphId(11),
        codepoint: 'x',
        cluster: 87,
        id: 9,
    }];
    let result = preprocess(&Cmap(&mode), &mut glyphs, &mut scratch, limit);
    write!(out, "{} ", u8::from(result.is_ok()))?;
    print_slots(out, &glyphs)?;
    print_slots(out, &scratch)?;
    writeln!(out)
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let sources = [
        0x61, 0x0f39, 0x0f71, 0x0f73, 0x0f74, 0x0f75, 0x0f76, 0x0f77, 0x0f78, 0x0f79, 0x0f81,
        0x0fb2, 0x0fc6,
    ];
    for a in sources {
        for b in sources {
            for c in sources {
                for mode in [0, 7, 15, 49, 113, 119, 126, 127] {
                    for limit in [2, 3, 9] {
                        test(&mut out, &[a, b, c], mode, limit)?;
                    }
                }
            }
        }
    }
    test(&mut out, &[], 127, 0)?;
    for length in [31, 32, 33, 250] {
        let pattern = [0x0f74, 0x0fc6, 0x0f71, 0x0f39, 0x0f73];
        let run = (0..length)
            .map(|i| pattern[i % pattern.len()])
            .collect::<Vec<_>>();
        test(&mut out, &run, 127, length * 3)?;
    }
    Ok(())
}
