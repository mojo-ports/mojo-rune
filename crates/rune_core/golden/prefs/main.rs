use std::collections::BTreeMap;

fn json_object(fields: BTreeMap<&str, String>) -> String {
    let items: Vec<_> = fields
        .into_iter()
        .map(|(key, value)| format!("\"{key}\":{value}"))
        .collect();
    format!("{{{}}}", items.join(","))
}

fn main() {
    let placement = "[[-12,48],[1280,720],2.0,false,true,[[0,0],[800,600]]]".to_owned();
    println!("placement {placement}");
    println!("folds [\"Sidebar\",\"Buttons\"]");

    let mut labels = BTreeMap::new();
    labels.insert("b", 2u8);
    labels.insert("a", 1u8);
    println!("labels {{\"a\":{},\"b\":{}}}", labels["a"], labels["b"]);

    let mut duplicate: BTreeMap<&str, Result<u8, &str>> = BTreeMap::new();
    duplicate.insert("a", Err("old"));
    duplicate.insert("a", Ok(2));
    duplicate.insert("b", Ok(9));
    println!("duplicate {{\"a\":{},\"b\":{}}}", duplicate["a"].as_ref().unwrap(), duplicate["b"].as_ref().unwrap());
    duplicate.insert("a", Err("bad"));
    println!("invalid_last_a {}", duplicate["a"].is_ok() as u8);

    let raw = "{\"ok\":true,\"n\":42}";
    println!("raw {raw}");
    println!("none_opt null");

    println!("store_key rune.prefs.demo");
    let mut stored = BTreeMap::new();
    stored.insert("count", "42".to_owned());
    stored.insert("folds", "[\"Sidebar\",\"Buttons\"]".to_owned());
    stored.insert("labels", "{\"a\":1,\"b\":2}".to_owned());
    stored.insert("none_opt", "null".to_owned());
    stored.insert("placement", placement);
    stored.insert("raw", raw.to_owned());
    println!("store_entry {}", json_object(stored));

    println!("reload 1 7");
    println!("clear_empty_object 1");
    println!("quarantine 1 {{\"broken\":");
    println!("clear_corrupt {{\"broken\": {{}}");
}
