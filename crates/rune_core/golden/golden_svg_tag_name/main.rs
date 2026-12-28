#[derive(Clone, Copy, PartialEq, Eq)]
struct Scan { end: usize, valid: bool }

fn stop(byte: u8) -> bool {
    byte.is_ascii_whitespace() || matches!(byte, b'/' | b'<' | b'=' | b'>' | b'"' | b'\'')
}
fn start(byte: u8) -> bool { byte.is_ascii_alphabetic() || byte == b'_' }
fn cont(byte: u8) -> bool { byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_' | b':' | b'.') }
fn bool_str(value: bool) -> &'static str { if value { "True" } else { "False" } }
fn scan(raw: &str, start_at: isize) -> Scan {
    let bytes = raw.as_bytes();
    let mut at = start_at.max(0).min(bytes.len() as isize) as usize;
    if at >= bytes.len() || stop(bytes[at]) { return Scan { end: at, valid: false }; }
    let mut valid = start(bytes[at]);
    at += 1;
    while at < bytes.len() && !stop(bytes[at]) { valid &= cont(bytes[at]); at += 1; }
    Scan { end: at, valid }
}
fn main() {
    for (raw, start_at) in [("path d=\"M0 0\"", 0), ("aria-label=\"x\"", 0), ("svg:bad?name>", 0), ("8path>", 0), ("/path>", 0), ("path>", -7), ("path>", 99)] {
        let result = scan(raw, start_at);
        println!("{} {}", result.end, bool_str(result.valid));
    }
}
