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

fn print_insertions(
    out: &mut impl Write,
    script: [u8; 4],
    chars: &[u32],
    dotted: Option<&GlyphId>,
) -> io::Result<()> {
    let mut glyphs: Vec<_> = chars
        .iter()
        .enumerate()
        .map(|(cluster, &cp)| GlyphInfo {
            gid: GlyphId(1),
            codepoint: char::from_u32(cp).unwrap(),
            cluster,
            ..GlyphInfo::default()
        })
        .collect();
    insert_vowel_constraints(
        Tag(script),
        &Cmap(dotted),
        &mut glyphs,
        &mut Vec::new(),
        usize::MAX,
    )
    .unwrap();
    for glyph in glyphs {
        if glyph.gid == GlyphId(2) {
            write!(out, "{} ", glyph.cluster)?;
        }
    }
    writeln!(out, ".")
}

fn main() -> io::Result<()> {
    let mut out = BufWriter::new(io::stdout().lock());
    let dotted = GlyphId(2);
    let scripts = [
        (*b"dev3", 0x900),
        (*b"bng3", 0x980),
        (*b"gur3", 0xa00),
        (*b"gjr3", 0xa80),
        (*b"ory3", 0xb00),
        (*b"tml3", 0xb80),
        (*b"tel3", 0xc00),
        (*b"knd3", 0xc80),
        (*b"mlm3", 0xd00),
        (*b"brah", 0x11000),
        (*b"khoj", 0x11200),
        (*b"sind", 0x11280),
        (*b"tirh", 0x11480),
        (*b"modi", 0x11600),
        (*b"takr", 0x11680),
    ];
    for (script, base) in scripts {
        for a in base..base + 128 {
            for b in base..base + 128 {
                print_insertions(&mut out, script, &[a, b], Some(&dotted))?;
            }
        }
    }

    let overlap = [0x0930, 0x094d, 0x0907, 0x0905, 0x0945, 0x0906];
    for a in overlap {
        for b in overlap {
            for c in overlap {
                print_insertions(&mut out, *b"dev3", &[a, b, c, a, b, c], Some(&dotted))?;
            }
        }
    }
    print_insertions(&mut out, *b"dev3", &[0x0905, 0x0945], None)?;
    print_insertions(
        &mut out,
        *b"dev3",
        &[0x0905, 0x0945],
        Some(&GlyphId::NOTDEF),
    )?;
    print_insertions(&mut out, *b"deva", &[0x0905, 0x0945], Some(&dotted))?;
    print_insertions(&mut out, *b"dev3", &[], Some(&dotted))?;
    print_insertions(&mut out, *b"dev3", &[0x0930], Some(&dotted))
}
