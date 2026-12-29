#![allow(dead_code, unused)]

// Reference driver for golden/cache_svg_fonts. It compiles the upstream rune-core BLAKE3 source
// and repeats the `SvgFontSnapshot::mix_hash` digest path of
// upstream/src/crates/rune-image/src/cache/svg_fonts.rs with `hash_svg_fonts_digest` from
// upstream/src/crates/rune-image/src/svg/options.rs (no svg-text feature needed for the digest).

#[path = "blake3.rs"]
mod blake3;

const NO_SVG_FONTS_HASH: [u8; 32] = [0u8; 32];

#[derive(Clone, Default)]
struct SvgFontSnapshot {
    inner: Option<[u8; 32]>,
}

impl SvgFontSnapshot {
    fn empty() -> Self {
        Self { inner: None }
    }

    fn from_digest(hash: [u8; 32]) -> Self {
        Self { inner: Some(hash) }
    }

    fn mix_hash(&self, hasher: &mut blake3::Hasher) {
        if let Some(ref fonts) = self.inner {
            hash_svg_fonts_digest(hasher, *fonts);
        }
    }
}

fn hash_svg_fonts_digest(hasher: &mut blake3::Hasher, fonts_hash: [u8; 32]) {
    if fonts_hash != NO_SVG_FONTS_HASH {
        hasher.update(b"\0rune-svg-fonts\0");
        hasher.update(&fonts_hash);
    }
}

fn digest_of(snapshot: &SvgFontSnapshot, prefix: &[u8]) -> String {
    let mut hasher = blake3::Hasher::new();
    hasher.update(prefix);
    snapshot.mix_hash(&mut hasher);
    hasher.finalize().to_hex().to_string()
}

fn ramp(seed: u8) -> [u8; 32] {
    let mut out = [0u8; 32];
    for i in 0..32 {
        out[i] = seed.wrapping_mul(31).wrapping_add(i as u8);
    }
    out
}

fn main() {
    let prefix = b"rune-image cache key prefix";
    println!("empty {}", digest_of(&SvgFontSnapshot::empty(), prefix));
    println!("zero_digest {}", digest_of(&SvgFontSnapshot::from_digest(NO_SVG_FONTS_HASH), prefix));
    println!("ramp7 {}", digest_of(&SvgFontSnapshot::from_digest(ramp(7)), prefix));
    println!("ff {}", digest_of(&SvgFontSnapshot::from_digest([0xffu8; 32]), b""));
    println!("ramp7_no_prefix {}", digest_of(&SvgFontSnapshot::from_digest(ramp(7)), b""));
}
