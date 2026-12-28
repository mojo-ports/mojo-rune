fn check_control_bytes(src: &str) -> Option<String> {
    for &byte in src.as_bytes() {
        if byte < 0x20 && !matches!(byte, b'\t' | b'\n' | b'\r') {
            if byte == 0 {
                return Some("SVG contains NUL byte".to_owned());
            }
            return Some(format!("SVG contains disallowed control byte 0x{byte:02x}"));
        }
    }
    None
}

fn main() {
    for raw in [
        "tab\t newline\n return\r",
        "unicode: λ",
        "A\0B",
        "A\u{7}\u{1}",
        "\u{1f}",
    ] {
        match check_control_bytes(raw) {
            Some(message) => println!("error:{message}"),
            None => println!("ok"),
        }
    }
}
