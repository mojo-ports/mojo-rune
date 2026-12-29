// Rust side of the bidi conformance golden (step 38.1). Reads BidiTest.txt and
// BidiCharacterTest.txt from RUNE_UCD_DIR and prints, for every test case, the levels and the
// visual order that rune_text::engine::bidi produces. golden.mojo prints the same lines.
//
// Line formats:
//   BT <lineno> <bitset> L=<levels> O=<order>   (BidiTest.txt; bitset 1 auto, 2 LTR, 4 RTL)
//   BC <lineno> P=<level> L=<levels> O=<order>  (BidiCharacterTest.txt)
// Levels print "x" where the file marks the character removed by X9. Order lists the
// original indices of the non-removed characters in visual order.

use std::fmt::Write as _;
use std::io::Write as _;

use rune_text::engine::bidi::{BidiResolver, reorder_visual};
use rune_text::engine::{BaseDirection, BidiLevel};
use rune_unicode::{BidiClass, BidiMirroringGlyph, bidi_mirroring_glyph, lookup};

fn class_of(name: &str) -> BidiClass {
    match name {
        "L" => BidiClass::LeftToRight,
        "R" => BidiClass::RightToLeft,
        "AL" => BidiClass::ArabicLetter,
        "EN" => BidiClass::EuropeanNumber,
        "ES" => BidiClass::EuropeanSeparator,
        "ET" => BidiClass::EuropeanTerminator,
        "AN" => BidiClass::ArabicNumber,
        "CS" => BidiClass::CommonSeparator,
        "NSM" => BidiClass::NonspacingMark,
        "BN" => BidiClass::BoundaryNeutral,
        "B" => BidiClass::ParagraphSeparator,
        "S" => BidiClass::SegmentSeparator,
        "WS" => BidiClass::WhiteSpace,
        "ON" => BidiClass::OtherNeutral,
        "LRE" => BidiClass::LeftToRightEmbedding,
        "LRO" => BidiClass::LeftToRightOverride,
        "RLE" => BidiClass::RightToLeftEmbedding,
        "RLO" => BidiClass::RightToLeftOverride,
        "PDF" => BidiClass::PopDirectionalFormat,
        "LRI" => BidiClass::LeftToRightIsolate,
        "RLI" => BidiClass::RightToLeftIsolate,
        "FSI" => BidiClass::FirstStrongIsolate,
        "PDI" => BidiClass::PopDirectionalIsolate,
        other => panic!("unknown class {other}"),
    }
}

/// Representative code point for a class; BidiTest.txt supplies the class, the code point is
/// only carried through the resolver.
fn rep_cp(name: &str) -> char {
    match name {
        "L" => 'A',
        "R" => '\u{05D0}',
        "AL" => '\u{0627}',
        "EN" => '1',
        "ES" => '+',
        "ET" => '#',
        "AN" => '\u{0660}',
        "CS" => ',',
        "NSM" => '\u{0300}',
        "BN" => '\u{00AD}',
        "B" => '\u{2029}',
        "S" => '\t',
        "WS" => ' ',
        "ON" => '!',
        "LRE" => '\u{202A}',
        "LRO" => '\u{202D}',
        "RLE" => '\u{202B}',
        "RLO" => '\u{202E}',
        "PDF" => '\u{202C}',
        "LRI" => '\u{2066}',
        "RLI" => '\u{2067}',
        "FSI" => '\u{2068}',
        _ => '\u{2069}',
    }
}

fn bidi_char(ch: char) -> (char, BidiClass, BidiMirroringGlyph) {
    let props = lookup(ch);
    let bracket = if props.is_bidi_mirrored() {
        bidi_mirroring_glyph(ch)
    } else {
        BidiMirroringGlyph::default()
    };
    (ch, props.bidi_class(), bracket)
}

/// Formats the levels (with `x` for removed characters) and the visual order of the rest.
fn format_case(resolver: &BidiResolver, removed: &[bool]) -> String {
    let n = removed.len();
    assert_eq!(resolver.levels.len(), n, "levels length");
    let mut out = String::from(" L=");
    for i in 0..n {
        if i > 0 {
            out.push(' ');
        }
        if removed[i] {
            out.push('x');
        } else {
            write!(out, "{}", resolver.levels[i].to_u8()).unwrap();
        }
    }
    let mut items: Vec<(usize, BidiLevel)> = (0..n)
        .filter(|&i| !removed[i])
        .map(|i| (i, resolver.levels[i]))
        .collect();
    reorder_visual(&mut items, |it| it.1);
    out.push_str(" O=");
    for (k, it) in items.iter().enumerate() {
        if k > 0 {
            out.push(' ');
        }
        write!(out, "{}", it.0).unwrap();
    }
    out
}

fn run_bidi_test(path: &str, out: &mut String) {
    let text = std::fs::read_to_string(path).expect("read BidiTest.txt");
    let mut removed: Vec<bool> = Vec::new();
    let mut resolver = BidiResolver::default();
    for (n, raw) in text.split('\n').enumerate() {
        let lineno = n + 1;
        if let Some(rest) = raw.strip_prefix("@Levels:") {
            removed = rest.split_whitespace().map(|t| t == "x").collect();
            continue;
        }
        if raw.is_empty() || raw.starts_with('#') || raw.starts_with('@') {
            continue;
        }
        let body = raw.split('#').next().unwrap();
        let Some((types, bits)) = body.split_once(';') else { continue };
        let chars: Vec<(char, BidiClass, BidiMirroringGlyph)> = types
            .split_whitespace()
            .map(|c| (rep_cp(c), class_of(c), BidiMirroringGlyph::default()))
            .collect();
        let bits: u32 = bits.trim().parse().expect("bitset");
        for mask in [1u32, 2, 4] {
            if bits & mask == 0 {
                continue;
            }
            let base = match mask {
                1 => BaseDirection::Auto,
                2 => BaseDirection::Ltr,
                _ => BaseDirection::Rtl,
            };
            resolver.resolve(chars.iter().copied(), base, false);
            writeln!(out, "BT {lineno} {mask}{}", format_case(&resolver, &removed)).unwrap();
        }
    }
}

fn run_char_test(path: &str, out: &mut String) {
    let text = std::fs::read_to_string(path).expect("read BidiCharacterTest.txt");
    let mut resolver = BidiResolver::default();
    for (n, raw) in text.split('\n').enumerate() {
        let lineno = n + 1;
        if raw.is_empty() || raw.starts_with('#') {
            continue;
        }
        let f: Vec<&str> = raw.split(';').collect();
        if f.len() < 5 {
            continue;
        }
        let chars: Vec<(char, BidiClass, BidiMirroringGlyph)> = f[0]
            .split_whitespace()
            .map(|c| bidi_char(char::from_u32(u32::from_str_radix(c, 16).unwrap()).unwrap()))
            .collect();
        let base = match f[1].trim() {
            "0" => BaseDirection::Ltr,
            "1" => BaseDirection::Rtl,
            _ => BaseDirection::Auto,
        };
        resolver.resolve(chars.iter().copied(), base, false);
        let removed: Vec<bool> = f[3].split_whitespace().map(|t| t == "x").collect();
        let plevel = resolver.base_level().to_u8();
        writeln!(out, "BC {lineno} P={plevel}{}", format_case(&resolver, &removed)).unwrap();
    }
}

fn main() {
    let dir = std::env::var("RUNE_UCD_DIR").expect("RUNE_UCD_DIR must name the UCD directory");
    let mut out = String::new();
    run_bidi_test(&format!("{dir}/BidiTest.txt"), &mut out);
    run_char_test(&format!("{dir}/BidiCharacterTest.txt"), &mut out);
    std::io::stdout().write_all(out.as_bytes()).unwrap();
}
