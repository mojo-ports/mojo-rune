// Reference for rune-text/src/layout/tabular/tables/run_tests.rs PosGlyphs cases.
#[derive(Clone)]
enum PosGlyphs {
    Inline { glyphs: [u16; 12], len: usize },
    Heap(Vec<u16>),
}

impl PosGlyphs {
    fn new() -> Self {
        Self::Inline { glyphs: [0; 12], len: 0 }
    }

    fn contains(&self, glyph: u16) -> bool {
        match self {
            Self::Inline { glyphs, len } => glyphs[..*len].contains(&glyph),
            Self::Heap(glyphs) => glyphs.contains(&glyph),
        }
    }

    fn push_unique(&mut self, glyph: u16) {
        if self.contains(glyph) {
            return;
        }
        match self {
            Self::Inline { glyphs, len } if *len < 12 => {
                glyphs[*len] = glyph;
                *len += 1;
            }
            Self::Inline { glyphs, len } => {
                let mut heap = Vec::with_capacity(24);
                heap.extend_from_slice(&glyphs[..*len]);
                heap.push(glyph);
                *self = Self::Heap(heap);
            }
            Self::Heap(glyphs) => glyphs.push(glyph),
        }
    }

    fn len(&self) -> usize {
        match self {
            Self::Inline { len, .. } => *len,
            Self::Heap(glyphs) => glyphs.len(),
        }
    }

    fn spilled(&self) -> bool {
        matches!(self, Self::Heap(_))
    }
}

fn main() {
    for count in [0usize, 1, 10, 12, 13, 24] {
        let mut set = PosGlyphs::new();
        for glyph in 1..=count as u16 {
            set.push_unique(glyph);
        }
        set.push_unique(1);
        println!("{count} {} {} {}", set.len(), u8::from(set.spilled()), u8::from(set.contains(1)));
    }
}
