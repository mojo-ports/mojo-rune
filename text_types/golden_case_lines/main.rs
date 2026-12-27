// Exact scalar predicates from rune-text-types/src/case/mod.rs.
fn is_hard_line_break(c: char) -> bool {
    matches!(c, '\n' | '\x0B' | '\x0C' | '\r' | '\u{0085}' | '\u{2028}' | '\u{2029}')
}

fn contains_hard_line_break(bytes: &[u8]) -> bool {
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'\n'..=b'\r' => return true,
            0xC2 if i + 1 < bytes.len() && bytes[i + 1] == 0x85 => return true,
            0xE2 if i + 2 < bytes.len()
                && bytes[i + 1] == 0x80
                && matches!(bytes[i + 2], 0xA8 | 0xA9) => return true,
            _ => i += 1,
        }
    }
    false
}

fn main() {
    for cp in 0..=0x10FFFF {
        let Some(c) = char::from_u32(cp) else { continue };
        let hard = is_hard_line_break(c);
        let found = contains_hard_line_break(c.encode_utf8(&mut [0; 4]).as_bytes());
        assert_eq!(hard, found, "U+{cp:04X}");
        if hard { println!("{cp}"); }
    }
}
