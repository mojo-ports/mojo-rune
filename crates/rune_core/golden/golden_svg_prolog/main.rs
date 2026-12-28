fn validate_xml_decl(pi: &str) -> Option<&'static str> {
    let Some(after_xml) = pi.strip_prefix("xml") else {
        return Some("XML processing instruction is not allowed");
    };
    let bytes = after_xml.as_bytes();
    if !bytes.first().is_some_and(u8::is_ascii_whitespace) {
        return Some("XML processing instruction is not allowed");
    }
    let mut i = 0usize;
    let mut seen_version = false;
    let mut seen_encoding = false;
    let mut seen_standalone = false;
    loop {
        let ws_start = i;
        while i < bytes.len() && bytes[i].is_ascii_whitespace() { i += 1; }
        if i >= bytes.len() { break; }
        if i == ws_start { return Some("malformed XML declaration"); }
        let start = i;
        while i < bytes.len() && !bytes[i].is_ascii_whitespace() && !matches!(bytes[i], b'=' | b'"' | b'\'' | b'<' | b'>' | b'?') { i += 1; }
        let key = &after_xml[start..i];
        while i < bytes.len() && bytes[i].is_ascii_whitespace() { i += 1; }
        if bytes.get(i) != Some(&b'=') { return Some("malformed XML declaration"); }
        i += 1;
        while i < bytes.len() && bytes[i].is_ascii_whitespace() { i += 1; }
        let Some(&quote @ (b'"' | b'\'')) = bytes.get(i) else { return Some("malformed XML declaration attribute"); };
        i += 1;
        let start = i;
        while i < bytes.len() && bytes[i] != quote { i += 1; }
        if i >= bytes.len() { return Some("unterminated XML declaration attribute"); }
        let value = &after_xml[start..i];
        i += 1;
        match key {
            "version" if !seen_version && matches!(value, "1.0" | "1.1") => seen_version = true,
            "encoding" if !seen_encoding && (value.eq_ignore_ascii_case("utf-8") || value.eq_ignore_ascii_case("us-ascii") || value.eq_ignore_ascii_case("ascii")) => seen_encoding = true,
            "standalone" if !seen_standalone && matches!(value, "yes" | "no") => seen_standalone = true,
            _ => return Some("disallowed XML declaration parameter \"version\""),
        }
    }
    if !seen_version { return Some("XML declaration missing version"); }
    None
}

fn main() {
    for input in [
        "xml version=\"1.0\"",
        "xml version='1.1' encoding=\"UTF-8\" standalone='yes'",
        "xml version=\"1.0\" encoding='ascii'",
        "xml-stylesheet href='x'",
        "xml encoding='utf-8'",
        "xml version='1.0' version='1.1'",
        "xml version=1.0",
        "xml version='1.0",
    ] {
        match validate_xml_decl(input) { Some(message) => println!("error:{message}"), None => println!("ok") }
    }
}
