fn normalize_emoji_family(family: Option<&str>) -> Option<String> {
    family.map(str::trim).filter(|s| !s.is_empty()).map(str::to_owned)
}

fn normalize_family_feature_key(family: &str) -> Option<String> {
    let mut s = family.trim();
    if s.len() >= 2
        && ((s.starts_with('"') && s.ends_with('"'))
            || (s.starts_with('\'') && s.ends_with('\'')))
    {
        s = s[1..s.len()-1].trim();
    }
    if s.is_empty() { None } else { Some(s.to_lowercase()) }
}

fn emit_optional(label: &str, value: Option<String>) {
    if let Some(s) = value { println!("{label} 1 {} {s}", s.len()); }
    else { println!("{label} 0 0 "); }
}

fn main() {
    for input in ["", "ABC", "ÄΣİẞK", "Straße", "ǅǄǆ"] {
        let lowered = input.to_lowercase();
        println!("lower {} {input} {} {lowered}", input.len(), lowered.len());
    }
    for input in ["  \" Noto Sans \"  ", "'İstanbul'", "  ", "Name", " name ", "\"Foo\"Bar\""] {
        emit_optional("feature", normalize_family_feature_key(input));
    }
    emit_optional("emoji", normalize_emoji_family(None));
    emit_optional("emoji", normalize_emoji_family(Some(" 	 ")));
    emit_optional("emoji", normalize_emoji_family(Some("  Twemoji 17  ")));
}
