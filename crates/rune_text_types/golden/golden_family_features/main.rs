#[derive(Clone)]
struct Feature { tag: [u8; 4], value: u16 }

fn push_feature(out: &mut Vec<Feature>, tag: [u8; 4], value: u16) {
    if let Some(old) = out.iter_mut().find(|f| f.tag == tag) { old.value = value; }
    else { out.push(Feature { tag, value }); }
}

fn normalize_feature_list(input: &[([u8; 4], u16)]) -> Vec<Feature> {
    let mut out = Vec::new();
    for &(tag, value) in input { push_feature(&mut out, tag, value); }
    out
}

fn css_features(css: &str) -> Vec<Feature> {
    let mut out = Vec::new();
    for item in css.split(',') {
        let mut parts = item.trim().split_whitespace();
        let Some(raw_tag) = parts.next() else { continue };
        let tag = raw_tag.trim_matches('\'').trim_matches('"').as_bytes();
        let Some(value) = parts.next().and_then(|v| v.parse::<u16>().ok()) else { continue };
        if tag.len() == 4 { push_feature(&mut out, [tag[0], tag[1], tag[2], tag[3]], value); }
    }
    out
}

fn family_key(family: &str) -> Option<String> {
    let mut s = family.trim();
    if s.len() >= 2 && ((s.starts_with('"') && s.ends_with('"')) || (s.starts_with('\'') && s.ends_with('\''))) {
        s = s[1..s.len()-1].trim();
    }
    if s.is_empty() { None } else { Some(s.to_lowercase()) }
}

fn main() {
    let input = [( *b"kern", 1), (*b"liga", 0), (*b"kern", 3)];
    for feature in normalize_feature_list(&input) {
        println!("feature {}", feature.value);
        println!("{}", std::str::from_utf8(&feature.tag).unwrap());
    }
    let entries = [
        ("Zulu", "'kern' 1"),
        ("  \"Noto Sans\" ", "'liga' 0, 'kern' 1"),
        ("zULU", "'kern' 0"),
        ("Noto Sans", ""),
        ("Alpha", "'smcp' 1"),
        ("   ", "'liga' 1"),
    ];
    let mut map: Vec<(String, Vec<Feature>)> = Vec::new();
    for (family, css) in entries {
        let Some(key) = family_key(family) else { continue };
        let features = css_features(css);
        if let Some(i) = map.iter().position(|e| e.0 == key) {
            if features.is_empty() { map.remove(i); }
            else { map[i].1 = features; }
        } else if !features.is_empty() {
            map.push((key, features));
            map.sort_by(|a, b| a.0.cmp(&b.0));
        }
    }
    for (family, features) in map {
        println!("family {family} {}", features.len());
        for feature in features {
            println!("{}", feature.value);
            println!("{}", std::str::from_utf8(&feature.tag).unwrap());
        }
    }
}
