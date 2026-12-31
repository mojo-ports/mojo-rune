const OPEN: &str = "\u{202f}\u{202f}\u{2066}";
const CLOSE: &str = "\u{2069}\u{202f}\u{202f}";

fn printable_mask(text: &str) -> Option<u128> {
    let mut mask = 0_u128;
    for &byte in text.as_bytes() {
        if !(0x20..0x7f).contains(&byte) {
            return None;
        }
        mask |= 1_u128 << byte;
    }
    Some(mask)
}

struct WidthAcc {
    x: f32,
    min_width: f32,
    max_width: f32,
    tail: Vec<f32>,
    wrap_anywhere: bool,
}

impl WidthAcc {
    fn new(wrap_anywhere: bool) -> Self {
        Self { x: 0.0, min_width: 0.0, max_width: 0.0, tail: Vec::new(), wrap_anywhere }
    }

    fn emit_line(&mut self, eof: bool) -> Option<()> {
        let mut raw_hang = 0.0_f32;
        for &advance in self.tail.iter().rev() {
            raw_hang += advance;
        }
        let hanging = if eof {
            raw_hang - (raw_hang - raw_hang.min(self.x).max(0.0))
        } else {
            raw_hang
        };
        let width = self.x - hanging;
        if !width.is_finite() { return None; }
        self.min_width = self.min_width.max(width);
        self.x = 0.0;
        self.tail.clear();
        Some(())
    }

    fn push(&mut self, bytes: &[u8], index: usize, advance: f32) -> Option<()> {
        if !(advance.is_finite() && advance > 0.0) { return None; }
        let byte = bytes[index];
        let is_space = byte == b' ';
        if self.x != 0.0 && index > 0 && !is_space {
            let before_before = index.checked_sub(2).map(|i| bytes[i]);
            let before = bytes[index - 1];
            let should_break = if before == b' ' && byte != b' ' {
                Some(true)
            } else if before == b'-' && byte.is_ascii_digit() {
                Some(before_before.is_some_and(|b| b.is_ascii_alphanumeric()))
            } else if before.is_ascii_alphanumeric() || b"$'(/<@[^_`{|\x7f".contains(&before) {
                Some(false)
            } else if b"!),./:;?]}".contains(&byte)
                || (before == b'-' && byte == b'$')
                || (before == b'?' && (byte == b'"' || byte == b'\''))
            {
                Some(false)
            } else if b"(<[{".contains(&byte) || before == b'-' || before == b'?' {
                Some(true)
            } else {
                None
            };
            let should_break = should_break?;
            if should_break || self.wrap_anywhere {
                if !(self.x + advance).is_finite() { return None; }
                self.emit_line(false)?;
            }
        }
        let next_x = self.x + advance;
        let next_max = self.max_width + advance;
        if !next_x.is_finite() || !next_max.is_finite() || next_max == f32::MAX { return None; }
        self.x = next_x;
        self.max_width = next_max;
        if is_space {
            if self.tail.len() == 16 { return None; }
            self.tail.push(advance);
        } else {
            self.tail.clear();
        }
        Some(())
    }

    fn finish(mut self) -> Option<(f32, f32)> {
        if self.x != 0.0 { self.emit_line(true)?; }
        Some((self.min_width, self.max_width))
    }
}

fn padded_inner(text: &str) -> Option<(&str, u128)> {
    let inner = text.strip_prefix(OPEN)?.strip_suffix(CLOSE)?;
    let bytes = inner.as_bytes();
    if bytes.is_empty() || bytes.len() > (u32::MAX as usize) - OPEN.len() - CLOSE.len() {
        return None;
    }
    let edge_ok = |b: u8| b.is_ascii_alphanumeric() || b == b'_';
    if !edge_ok(bytes[0]) || !edge_ok(bytes[bytes.len() - 1]) { return None; }
    let mut mask = 0_u128;
    for (i, &byte) in bytes.iter().enumerate() {
        if !(0x21..0x7f).contains(&byte) { return None; }
        if i > 0 {
            let before = bytes[i - 1];
            let before_before = i.checked_sub(2).map(|j| bytes[j]);
            let should_break = if before.is_ascii_alphanumeric() || b"$'(/<@[^_`{|\x7f".contains(&before) {
                Some(false)
            } else if b"!),./:;?]}".contains(&byte)
                || (before == b'-' && byte == b'$')
                || (before == b'?' && (byte == b'"' || byte == b'\''))
            {
                Some(false)
            } else if before == b'-' && byte.is_ascii_digit() {
                Some(before_before.is_some_and(|b| b.is_ascii_alphanumeric()))
            } else if b"(<[{".contains(&byte) || before == b'-' || before == b'?' {
                Some(true)
            } else {
                None
            };
            if should_break? { return None; }
        }
        mask |= 1_u128 << byte;
    }
    Some((inner, mask))
}

fn main() {
    let mask = printable_mask("Hello!").unwrap();
    let bad_mask = printable_mask("bad\ntext").is_none();
    println!("ascii|{mask}|{}", usize::from(bad_mask));

    let text = "ab cd";
    let mut acc = WidthAcc::new(false);
    for (index, &byte) in text.as_bytes().iter().enumerate() {
        let advance = 1.0 + (byte % 4) as f32 * 0.25;
        acc.push(text.as_bytes(), index, advance).unwrap();
    }
    let (min_width, max_width) = acc.finish().unwrap();
    println!("width|{}|{}", min_width.to_bits(), max_width.to_bits());

    let anywhere_text = "abc";
    let mut anywhere_acc = WidthAcc::new(true);
    for (index, _) in anywhere_text.as_bytes().iter().enumerate() {
        anywhere_acc.push(anywhere_text.as_bytes(), index, 1.0).unwrap();
    }
    let (anywhere_min, anywhere_max) = anywhere_acc.finish().unwrap();
    println!("wrap|{}|{}", anywhere_min.to_bits(), anywhere_max.to_bits());

    let padded = format!("{OPEN}abc42{CLOSE}");
    let scanned = padded_inner(&padded).unwrap();
    let reject_space = padded_inner(&format!("{OPEN}a b{CLOSE}")).is_none();
    let reject_edge = padded_inner(&format!("{OPEN}-abc{CLOSE}")).is_none();
    println!("padded|1|{}|{}|{}|{}", scanned.0, scanned.1, usize::from(reject_space), usize::from(reject_edge));
}
