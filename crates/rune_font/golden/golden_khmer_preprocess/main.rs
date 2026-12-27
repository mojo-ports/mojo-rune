use std::io::{self, BufWriter, Write};

#[derive(Clone, Copy, PartialEq, Eq)]
struct GlyphId(u16);

impl GlyphId {
    const NOTDEF: Self = Self(0);
}

struct Cmap<'a>(&'a Option<GlyphId>);

impl Cmap<'_> {
    fn map(&self, ch: char) -> Option<GlyphId> {
        assert_eq!(ch, '\u{17c1}');
        *self.0
    }
}

#[derive(Clone, Copy)]
struct GlyphInfo {
    gid: GlyphId,
    codepoint: char,
    cluster: u32,
    mask: u32,
    syllable: u8,
    indic_cat: u8,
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
    env!("KHMER_PREPROCESS_ORACLE_DIR"),
    "/khmer_preprocess.rs"
));

fn print_slots(out: &mut impl Write, slots: &[GlyphInfo]) -> io::Result<()> {
    for slot in slots {
        write!(
            out,
            "{}:{}:{}:{}:{}:{} ",
            u32::from(slot.codepoint),
            slot.gid.0,
            slot.cluster,
            slot.mask,
            slot.syllable,
            slot.indic_cat,
        )?;
    }
    write!(out, "|")
}

fn test(
    out: &mut impl Write,
    chars: &[u32],
    prefix: Option<GlyphId>,
    mode: usize,
    limit: usize,
) -> io::Result<()> {
    let mut glyphs: Vec<_> = chars
        .iter()
        .enumerate()
        .map(|(index, &cp)| GlyphInfo {
            gid: if mode == 2 && index % 2 == 0 {
                GlyphId(0)
            } else {
                GlyphId(100 + index as u16)
            },
            codepoint: char::from_u32(cp).unwrap(),
            cluster: if mode == 1 {
                (chars.len() - index / 2) as u32
            } else {
                index as u32
            },
            mask: 1 << (index % 8),
            syllable: 42,
            indic_cat: 91,
        })
        .collect();
    let mut scratch = vec![GlyphInfo {
        gid: GlyphId(11),
        codepoint: 'x',
        cluster: 87,
        mask: 9,
        syllable: 41,
        indic_cat: 31,
    }];
    let result = preprocess(&Cmap(&prefix), &mut glyphs, &mut scratch, limit);
    write!(out, "{} ", u8::from(result.is_ok()))?;
    print_slots(out, &glyphs)?;
    print_slots(out, &scratch)?;
    writeln!(out)
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let sources = [0x61, 0x1780, 0x179a, 0x17c1, 0x17c4, 0x17d2, 0x17c7, 0x200d];
    for a in sources {
        for b in sources {
            for c in sources {
                for d in sources {
                    for (mode, prefix) in
                        [(0, None), (1, Some(GlyphId(301))), (2, Some(GlyphId(301)))]
                    {
                        for limit in [3, 4, 8] {
                            test(&mut out, &[a, b, c, d], prefix, mode, limit)?;
                        }
                    }
                }
            }
        }
    }
    test(&mut out, &[], Some(GlyphId(301)), 0, 0)?;
    test(&mut out, &[0x61; 520], Some(GlyphId(301)), 0, 520)?;
    test(&mut out, &[0x17c7; 520], Some(GlyphId(301)), 0, 520)?;
    test(&mut out, &[0x17c4; 260], Some(GlyphId(301)), 1, 520)
}
