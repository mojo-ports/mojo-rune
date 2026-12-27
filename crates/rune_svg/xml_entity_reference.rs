// Regenerate from the repository root:
// rustc --edition 2024 crates/rune_svg/xml_entity_reference.rs -o /tmp/rune-xml-entity-reference
// /tmp/rune-xml-entity-reference > crates/rune_svg/xml_entity_expected.tsv
#![allow(dead_code)]

#[path = "../../upstream/src/crates/rune-svg/src/xml/entity.rs"]
mod entity;
#[path = "../../upstream/src/crates/rune-svg/src/limits.rs"]
mod limits;

use entity::{EntityTable, decode_xml_text};

fn main() {
    let names: Vec<String> = (0..=10).map(|i| format!("d{i}")).collect();
    let links: Vec<String> = (1..=10).map(|i| format!("&d{i};")).collect();
    let long_name = "x".repeat(256);
    let mut entities = EntityTable::default();
    for (name, value) in [
        ("a", "😀"),
        ("b", "&a;&amp;"),
        ("unit", "x"),
        ("empty", ""),
        ("cycle", "&cycle;"),
        ("invalid", "&missing;"),
        ("é", "漢"),
        (long_name.as_str(), "long"),
    ] {
        entities.map.insert(name.as_bytes(), value);
    }
    for (name, link) in names.iter().zip(&links) {
        entities.map.insert(name.as_bytes(), link);
    }
    entities.map.insert(names[10].as_bytes(), "ok");

    let cases = [
        ("", 0, 0),
        ("literal café 漢 😀", 0, 0),
        ("&amp;&lt;&gt;&quot;&apos;", 0, 0),
        ("&#65;&#x41;&#X1f600;&#1114111;", 0, 0),
        ("&amp;a; &#38;lt;", 0, 0),
        ("&#00000065;&#x+41;&#+65;", 0, 0),
        ("pré&b;&é;終", 100, 2),
        ("&empty;&empty;", 0, 0),
        ("&", 100, 0),
        ("a&missing", 100, 0),
        ("&;", 100, 0),
        ("&missing;", 100, 0),
        ("&AMP;", 100, 0),
        ("&#;", 100, 0),
        ("&#x;", 100, 0),
        ("&#x+;", 100, 0),
        ("&#-1;", 100, 0),
        ("&#xG;", 100, 0),
        ("&#１２;", 100, 0),
        ("&#000000065;", 100, 0),
        ("&#0;", 100, 0),
        ("&#xD800;", 100, 0),
        ("&#x110000;", 100, 0),
        ("&#xFFFFFFFF;", 100, 0),
        ("&cycle;", 1000, 0),
        ("&d1;", 1000, 0),
        ("&d0;", 1000, 0),
        ("&a;", 5, 1),
        ("&a;", 4, 1),
        ("é&a;", 5, 0),
        ("&a; trailing", 4, 0),
        ("&unit;&unit;", 100, usize::MAX - 1),
        ("&unit;", usize::MAX, usize::MAX),
        ("&invalid;", 100, 0),
    ];
    println!("# Initial bytes\tBudget\tInput\tFinal bytes\tStatus\tOutput or error");
    for (raw, max, initial) in cases {
        row(raw, max, initial, &entities);
    }
    for count in [254, 255, 256] {
        row(&"&unit;".repeat(count), 1000, 0, &entities);
    }
    for name in [&long_name, &format!("{long_name}x")] {
        row(&format!("&{name};"), 100, 0, &entities);
    }
}

fn row(raw: &str, max: usize, initial: usize, entities: &EntityTable<'_>) {
    let mut expanded = initial;
    let (status, result) = match decode_xml_text(raw, entities, max, &mut expanded) {
        Ok(value) => ("ok", value),
        Err(error) => ("err", error.to_string()),
    };
    println!("{initial}\t{max}\t{raw}\t{expanded}\t{status}\t{result}");
}
