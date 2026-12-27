// Standalone reference for font_types.rs family-list and script-map behavior.
fn emoji_family_list(list: &str) -> Vec<String> {
    let s = list.trim();
    if s.is_empty() {
        return Vec::new();
    }
    let quoted = s.len() >= 2
        && ((s.starts_with('"') && s.ends_with('"'))
            || (s.starts_with('\'') && s.ends_with('\'')));
    if !s.contains(',') && !quoted {
        return vec![s.to_owned()];
    }
    // Golden fixtures below use names and generic CSS family identifiers. The
    // Rust CSS parser maps generic identifiers to Generic, which this helper drops.
    let mut out = Vec::new();
    let mut quote = None;
    let mut escaped = false;
    let mut start = 0;
    for (i, c) in s.char_indices() {
        if escaped { escaped = false; continue; }
        if c == '\\' { escaped = true; continue; }
        if let Some(q) = quote {
            if c == q { quote = None; }
        } else if c == '"' || c == '\'' {
            quote = Some(c);
        } else if c == ',' {
            push_named(&mut out, &s[start..i]);
            start = i + 1;
        }
    }
    push_named(&mut out, &s[start..]);
    out
}

fn push_named(out: &mut Vec<String>, raw: &str) {
    let mut s = raw.trim();
    if s.starts_with('"') && s.ends_with('"') && s.len() >= 2 {
        s = &s[1..s.len()-1];
    } else if s.starts_with('\'') && s.ends_with('\'') && s.len() >= 2 {
        s = &s[1..s.len()-1];
    }
    let unescaped = s.replace("\\\\,", ",");
    let lower = unescaped.to_ascii_lowercase();
    if !matches!(lower.as_str(), "serif" | "sans-serif" | "monospace" | "cursive" | "fantasy" | "system-ui" | "ui-serif" | "ui-sans-serif" | "ui-monospace") {
        out.push(unescaped.trim().to_owned());
    }
}

fn script_families(list: &str) -> Vec<String> {
    let mut out = Vec::new();
    for family in emoji_family_list(list) {
        let family = family.trim().to_owned();
        if !family.is_empty() && !out.contains(&family) { out.push(family); }
    }
    out
}

fn main() {
    for input in ["Twemoji 17", "'.Apple Color Emoji UI'", "\"A, B\", C", "serif, Noto Color Emoji", "   ", "Noto Color Emoji, Noto Color Emoji", "\"A\\\\, B\", Inter"] {
        let emoji = emoji_family_list(input);
        println!("emoji {}", emoji.len());
        for value in emoji { println!("{} {}", value.len(), value); }
        let scripts = script_families(input);
        println!("scripts {}", scripts.len());
        for value in scripts { println!("{} {}", value.len(), value); }
    }
    let mut map: Vec<([u8; 4], Vec<String>)> = Vec::new();
    for (tag, list) in [(b"Latn", "Latin Fallback, Shared"), (b"Arab", "Arabic Fallback"), (b"latn", "Shared, Second"), (b"Hani", "Han Fallback")] {
        let tag = [tag[0].to_ascii_uppercase(), tag[1].to_ascii_lowercase(), tag[2].to_ascii_lowercase(), tag[3].to_ascii_lowercase()];
        let families = script_families(list);
        if families.is_empty() { continue; }
        let slot = if let Some(i) = map.iter().position(|e| e.0 == tag) { i } else { map.push((tag, Vec::new())); map.len()-1 };
        for family in families { if !map[slot].1.contains(&family) { map[slot].1.push(family); } }
    }
    map.sort_by_key(|e| e.0);
    for (tag, families) in map {
        println!("map {}{}{}{} {}", tag[0] as char, tag[1] as char, tag[2] as char, tag[3] as char, families.len());
        for family in families { println!("{} {}", family.len(), family); }
    }
}
