use crate::spans::{BlobBuilder, Messages, blob, validate_spans};
use crate::storage::{MessageStore, StrTable};

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{:02x}", x)).collect()
}

fn enc(o: Option<&str>) -> String {
    match o {
        Some(s) => format!("s:{}", hex(s.as_bytes())),
        None => "-".to_string(),
    }
}

fn enc_pair(o: Option<(&str, &str)>) -> String {
    match o {
        Some((a, b)) => format!("w:{}:{}", hex(a.as_bytes()), hex(b.as_bytes())),
        None => "-".to_string(),
    }
}

fn samples() -> [&'static str; 7] {
    [
        "hi",
        "",
        "caf\u{e9}",
        "\u{65e5}\u{672c}\u{8a9e}",
        "\u{0645}\u{0631}\u{062d}\u{0628}\u{0627}",
        "\u{1f680}\u{1f30d}",
        "\u{2066}LTR\u{2069}",
    ]
}

fn items(count: usize) -> Vec<Option<String>> {
    let s = samples();
    (0..count)
        .map(|i| {
            if i % 5 == 2 {
                None
            } else {
                Some(s[i % s.len()].to_string())
            }
        })
        .collect()
}

fn leak_msgs(text: &str, spans: &[u8]) -> Messages {
    Messages::new(
        Box::leak(text.to_string().into_boxed_str()),
        Box::leak(spans.to_vec().into_boxed_slice()),
    )
}

fn case_blob(name: &str, items: &[Option<String>]) {
    let mut b = BlobBuilder::with_capacity(items.len());
    for it in items {
        match it {
            Some(m) => b.push(m),
            None => b.push_missing(),
        }
    }
    let (text, spans) = b.finish();
    println!("blob {name} text={} spans={}", hex(text.as_bytes()), hex(&spans));
    let ok = validate_spans(&text, &spans, items.len()).is_ok();
    println!("validate {name} {}", if ok { "ok" } else { "err" });
    let m = leak_msgs(&text, &spans);
    for i in 0..items.len() + 2 {
        println!("get {name} {i} {}", enc(m.get(i)));
        println!("iso {name} {i} {}", enc(m.get_isolated(i)));
    }
}

fn case_raw(name: &str, text: &str, spans: &[u8], keys: usize) {
    let ok = validate_spans(text, spans, keys).is_ok();
    println!("validate {name} {}", if ok { "ok" } else { "err" });
    let m = leak_msgs(text, spans);
    for i in 0..keys + 2 {
        println!("get {name} {i} {}", enc(m.get(i)));
        println!("iso {name} {i} {}", enc(m.get_isolated(i)));
    }
}

fn b1() -> (String, Vec<u8>) {
    let mut b = BlobBuilder::with_capacity(3);
    b.push("hi");
    b.push_missing();
    b.push("");
    b.finish()
}

fn b2() -> (String, Vec<u8>) {
    let mut b = BlobBuilder::with_capacity(2);
    b.push("\u{e9}");
    b.push("z");
    b.finish()
}

fn store_lines(tag: &str, s: MessageStore, locales: usize, keys: usize) {
    for l in 0..locales {
        println!("{tag} present {l} {}", s.present(l));
        println!("{tag} web {l} {}", enc_pair(s.web_assets(l)));
        for k in 0..keys {
            println!("{tag} get {l} {k} {}", enc(s.get_message(l, k)));
            println!("{tag} iso {l} {k} {}", enc(s.get_message_isolated(l, k)));
        }
    }
}

pub fn run() {
    let counts = [0usize, 1, 2, 3, 31, 32, 33, 64, 65, 100, 4294];
    for &c in &counts {
        case_blob(&format!("n{c}"), &items(c));
    }
    let max16 = "a".repeat(65534);
    case_blob(
        "thr16",
        &[Some(max16), None, Some(String::new()), Some("end".to_string())],
    );
    let min32 = "b".repeat(65535);
    case_blob(
        "thr32",
        &[Some(min32.clone()), None, Some(String::new()), Some("end".to_string())],
    );
    case_blob("thr32_small", &[Some(min32), None, Some("z".to_string())]);

    // Legacy table: key 0 absent, then (0,5), (5,0), (5,6) over "hello" + "日本".
    let legacy: Vec<u8> = [
        0xFFFF_FFFFu32.to_le_bytes(),
        0u32.to_le_bytes(),
        0u32.to_le_bytes(),
        5u32.to_le_bytes(),
        5u32.to_le_bytes(),
        0u32.to_le_bytes(),
        5u32.to_le_bytes(),
        6u32.to_le_bytes(),
    ]
    .concat();
    case_raw("legacy", "hello\u{65e5}\u{672c}", &legacy, 4);

    // Storage: StrTable.
    let sl = StrTable::Slice(&["a", "", "bc"]);
    for i in 0..4 {
        println!("str slice {i} {}", enc(sl.get(i)));
    }
    let pk = StrTable::Packed { pool: "abc", offs: &[0u32, 1, 1, 3] };
    for i in 0..4 {
        println!("str packed {i} {}", enc(pk.get(i)));
    }
    let bad = StrTable::Packed { pool: "\u{e9}", offs: &[0u32, 1, 2] };
    for i in 0..2 {
        println!("str bad {i} {}", enc(bad.get(i)));
    }

    // Storage: MessageStore::Slice.
    let (t1, s1) = b1();
    let slice_msgs: &'static [Messages] = Box::leak(
        vec![
            leak_msgs(&t1, &s1),
            Messages::later(),
            Messages::later_web("t1", "s1"),
        ]
        .into_boxed_slice(),
    );
    store_lines("slice", MessageStore::Slice(slice_msgs), 4, 3);

    // Storage: MessageStore::Split.
    let web: &'static [&'static str] = &["x1", "y1", "x2", "y2"];
    let split = MessageStore::Split {
        source: Box::leak(Box::new(leak_msgs(&t1, &s1))),
        rest: Box::leak(
            vec![Messages::later_web("x/1", "y/1"), Messages::later()].into_boxed_slice(),
        ),
        web_assets: StrTable::Slice(web),
    };
    store_lines("split", split, 4, 3);

    // Storage: MessageStore::PackedEmbedded (two locales, slots are later()).
    let (t2, s2) = b2();
    let text = format!("{t1}{t2}");
    let spans_all: Vec<u8> = [s1.clone(), s2.clone()].concat();
    let text_offs: &'static [u32] = Box::leak(
        vec![0u32, t1.len() as u32, (t1.len() + t2.len()) as u32].into_boxed_slice(),
    );
    let spans_offs: &'static [u32] = Box::leak(
        vec![0u32, s1.len() as u32, (s1.len() + s2.len()) as u32].into_boxed_slice(),
    );
    let packed = MessageStore::PackedEmbedded {
        text: Box::leak(text.into_boxed_str()),
        text_offs,
        spans: Box::leak(spans_all.into_boxed_slice()),
        spans_offs,
        slots: Box::leak(vec![Messages::later(), Messages::later()].into_boxed_slice()),
    };
    store_lines("packed", packed, 3, 3);
}
