fn validate_entities(raw: &str) -> Option<String> {
    let mut rest = raw;
    while let Some(i) = rest.find('&') {
        let after = &rest[i + 1..];
        let Some(semi) = after.find(';') else {
            return Some("malformed XML entity".to_owned());
        };
        match &after[..semi] {
            "amp" | "lt" | "gt" | "quot" | "apos" => {}
            ent => return Some(format!("disallowed XML entity &{ent};")),
        }
        rest = &after[semi + 1..];
    }
    None
}

fn main() {
    for raw in [
        "plain text",
        "&amp;&lt;&gt;&quot;&apos;",
        "A&amp;B",
        "&custom;",
        "&#106;",
        "&#x6a;",
        "unfinished&",
        "&amp; then &unknown;",
    ] {
        match validate_entities(raw) {
            Some(message) => println!("error:{message}"),
            None => println!("ok"),
        }
    }
}
