fn validate(tag: &str, name: &str, value: &str) -> Option<String> {
    let lower = name.to_ascii_lowercase();
    let local = lower.rsplit(':').next().unwrap_or(&lower);
    let forbidden_attrs = ["href", "src", "action", "formaction", "data", "poster", "background", "dynsrc", "lowsrc", "filter", "clip-path", "clippath", "mask", "marker", "marker-start", "marker-mid", "marker-end"];
    if lower.starts_with("on") || local.starts_with("on") || forbidden_attrs.contains(&lower.as_str()) || forbidden_attrs.contains(&local) {
        return Some(format!("disallowed attribute {name:?} on <{tag}>"));
    }
    let compact: String = value.bytes().filter(|b| !b.is_ascii_whitespace() && !b.is_ascii_control()).map(|b| (b as char).to_ascii_lowercase()).collect();
    for bad in ["url(", "javascript:", "vbscript:", "data:", "http:", "https:", "file:", "ftp:", "blob:", "filesystem:", "about:", "ws:", "wss:", "expression(", "@import"] {
        if compact.contains(bad) { return Some(format!("disallowed reference {bad:?} in attribute {name:?} on <{tag}>")); }
    }
    None
}
fn main() {
    for (tag, name, value) in [
        ("path", "d", "M0 0"),
        ("svg", "ONLOAD", "alert(1)"),
        ("path", "svg:onClick", "x"),
        ("path", "xlink:href", "#x"),
        ("path", "aria-label", "java\tscript:alert(1)"),
        ("path", "style", "u r l (#paint)"),
        ("path", "aria-label", "safe text"),
    ] {
        match validate(tag, name, value) { Some(message) => println!("error:{message}"), None => println!("ok") }
    }
}
