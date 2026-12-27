extern crate alloc;

use std::io::{self, BufWriter, Write};

mod error {
    #[derive(Debug)]
    pub enum FontError {
        ExpansionLimitExceeded,
    }
}

mod be {
    use crate::error::FontError;

    #[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
    pub struct GlyphId(pub u16);

    impl GlyphId {
        pub const NOTDEF: Self = Self(0);
    }

    pub struct Tag(pub [u8; 4]);

    impl Tag {
        pub fn to_bytes(&self) -> [u8; 4] {
            self.0
        }
    }

    pub fn try_reserve<T>(vec: &mut Vec<T>, additional: usize) -> Result<(), FontError> {
        vec.try_reserve(additional)
            .map_err(|_| FontError::ExpansionLimitExceeded)
    }
}

mod cmap {
    use crate::be::GlyphId;

    pub struct Cmap<'a>(pub Option<&'a GlyphId>);

    impl Cmap<'_> {
        pub fn map(&self, ch: char) -> Option<GlyphId> {
            assert_eq!(ch, '\u{25cc}');
            self.0.copied()
        }
    }
}

mod ot {
    pub mod layout {
        use crate::be::GlyphId;

        #[derive(Clone, Copy, Default)]
        pub struct GlyphInfo {
            pub feat_mask: u64,
            pub payload: usize,
            pub gid: GlyphId,
            pub codepoint: char,
            pub cluster: usize,
            pub mask: u32,
            pub allow_rtlm: bool,
        }
    }
}

// Compile the private upstream helper directly. The types above supply its glyph and cmap inputs.
#[path = "../../../../upstream/src/crates/rune-font/src/ot/complex/use_shaper/vowel_constraints.rs"]
mod vowel_constraints;

use be::{GlyphId, Tag};
use cmap::Cmap;
use ot::layout::GlyphInfo;
use vowel_constraints::insert_vowel_constraints;

fn test(
    out: &mut impl Write,
    tag: [u8; 4],
    chars: &[u32],
    dotted: Option<&GlyphId>,
    limit: usize,
) -> io::Result<()> {
    let mut glyphs: Vec<_> = chars
        .iter()
        .enumerate()
        .map(|(i, &cp)| GlyphInfo {
            gid: GlyphId(100 + i as u16),
            codepoint: char::from_u32(cp).unwrap(),
            cluster: 25 - i / 2,
            mask: 1 << i,
            allow_rtlm: i % 2 != 0,
            feat_mask: 1001 + i as u64,
            payload: 200 + i,
        })
        .collect();
    let mut scratch = vec![GlyphInfo {
        gid: GlyphId(40),
        codepoint: 'x',
        cluster: 80,
        mask: 34,
        allow_rtlm: true,
        feat_mask: 50,
        payload: 19,
    }];
    let ok =
        insert_vowel_constraints(Tag(tag), &Cmap(dotted), &mut glyphs, &mut scratch, limit).is_ok();
    write!(out, "{} ", u8::from(ok))?;
    for slots in [&glyphs, &scratch] {
        for slot in slots {
            write!(
                out,
                "{}:{}:{}:{}:{}:{}:{} ",
                slot.codepoint as u32,
                slot.gid.0,
                slot.cluster,
                slot.mask,
                u8::from(slot.allow_rtlm),
                slot.feat_mask,
                slot.payload,
            )?;
        }
        write!(out, "|")?;
    }
    writeln!(out)
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let maps = [None, Some(&GlyphId::NOTDEF), Some(&GlyphId(321))];
    let pairs = [
        (*b"dev3", 0x0905, 0x0945),
        (*b"bng3", 0x0985, 0x09be),
        (*b"gur3", 0x0a05, 0x0a3e),
        (*b"gjr3", 0x0a85, 0x0abe),
        (*b"ory3", 0x0b05, 0x0b3e),
        (*b"tml3", 0x0b85, 0x0bc2),
        (*b"tel3", 0x0c12, 0x0c4c),
        (*b"knd3", 0x0c89, 0x0cbe),
        (*b"mlm3", 0x0d07, 0x0d57),
        (*b"brah", 0x11005, 0x11038),
        (*b"khoj", 0x11200, 0x1122c),
        (*b"sind", 0x112b0, 0x112e0),
        (*b"tirh", 0x11481, 0x114b0),
        (*b"modi", 0x11600, 0x11639),
        (*b"takr", 0x11680, 0x116ad),
        (*b"deva", 0x0905, 0x0945),
    ];
    for (tag, a, b) in pairs {
        let reps = [a - 1, a, a + 1, b - 1, b, b + 1];
        for x in reps {
            for y in reps {
                for mapped in maps {
                    for limit in 0..8 {
                        test(&mut out, tag, &[x, y, a, b, a], mapped, limit)?;
                    }
                }
            }
        }
    }
    let reps = [0x0930, 0x094d, 0x0907, 0x0905, 0x0945];
    for a in reps {
        for b in reps {
            for c in reps {
                for mapped in maps {
                    for limit in 3..9 {
                        test(&mut out, *b"dev3", &[a, b, c, a, b, c], mapped, limit)?;
                    }
                }
            }
        }
    }
    test(&mut out, *b"dev3", &[], Some(&GlyphId(321)), 0)?;
    test(&mut out, *b"dev3", &[0x0905], Some(&GlyphId(321)), 0)
}
