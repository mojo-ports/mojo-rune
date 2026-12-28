// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/spotlight.rs
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Golden driver (Rust side): same cases and record format as golden/spotlight/golden.mojo.
// Built by golden/spotlight/run.sh against a copy of upstream spotlight.rs with the macOS cfg
// branches disabled (non-macOS behaviour).
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use spotlight_golden::spotlight::*;

fn esc(s: &str) -> String {
    s.replace('\0', "\\0")
}

fn nul(s: &str) -> String {
    s.replace('|', "\0")
}

fn opt(o: Option<&str>) -> String {
    match o {
        Some(s) => esc(s),
        None => "<none>".to_string(),
    }
}

fn py(b: bool) -> &'static str {
    if b { "True" } else { "False" }
}

fn err_text(e: &SpotlightError) -> String {
    match e {
        SpotlightError::Unsupported => "Err(Unsupported)".to_string(),
        SpotlightError::Invalid(m) => format!("Err(Invalid:{})", esc(m)),
        SpotlightError::Failed(m) => format!("Err(?:{})", esc(m)),
    }
}

fn res_str<T>(r: &Result<T, SpotlightError>, ok: String) -> String {
    match r {
        Ok(_) => format!("Ok:{ok}"),
        Err(e) => err_text(e),
    }
}

fn res_unit(r: &Result<(), SpotlightError>) -> String {
    match r {
        Ok(()) => "Ok".to_string(),
        Err(e) => err_text(e),
    }
}

fn strings() -> Vec<&'static str> {
    vec!["", " ", "  abc  ", "a|b", "|", " |a| ", "\tx\n", "doc:42", "é unicode", " a b ", "|  |"]
}

fn png(mode: u32) -> Vec<u8> {
    match mode {
        1 => vec![0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3],
        2 => vec![0x89, 0x50, 0x4E],
        3 => vec![0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1B, 0x0A, 1],
        _ => Vec::new(),
    }
}

fn st(secs: i64) -> SystemTime {
    if secs >= 0 {
        UNIX_EPOCH + Duration::from_secs(secs as u64)
    } else {
        UNIX_EPOCH - Duration::from_secs(secs.unsigned_abs())
    }
}

#[allow(clippy::too_many_arguments)]
fn item_case(
    id: &str,
    title: &str,
    domain: &str,
    desc: &str,
    kws: &[&str],
    ctype: &str,
    url: &str,
    png_mode: u32,
    exp: Option<i64>,
) -> SpotlightItem {
    let mut it = SpotlightItem::new(nul(id), nul(title))
        .domain(nul(domain))
        .description(nul(desc));
    for k in kws {
        it = it.keyword(nul(k));
    }
    it = it.content_type(nul(ctype)).thumbnail_url(nul(url));
    if png_mode == 4 {
        it = it.thumbnail_png(Vec::new());
    } else if png_mode != 0 {
        it = it.thumbnail_png(png(png_mode));
    }
    if let Some(e) = exp {
        it = it.expiration(st(e));
    }
    it
}

fn print_item(idx: usize, it: &SpotlightItem) {
    let kws = it.keyword_list().iter().map(|k| esc(k)).collect::<Vec<_>>().join(",");
    let png_len: i64 = it.thumbnail_png_bytes().map_or(-1, |b| b.len() as i64);
    let exp = match it.expiration_unix_secs() {
        Some(v) => v.to_string(),
        None => "<none>".to_string(),
    };
    println!(
        "ITEM {} id={} title={} domain={} desc={} kws=[{}] ctype={} png={} url={} exp={}",
        idx,
        esc(it.id()),
        esc(it.title()),
        opt(it.domain_id()),
        opt(it.description_text()),
        kws,
        esc(it.content_type_id()),
        png_len,
        opt(it.thumbnail_url_str()),
        exp
    );
}

fn main() {
    for (i, s0) in strings().iter().enumerate() {
        let s = nul(s0);
        println!("NORM {} {} {}", i, esc(&normalize_text(&s)), opt(normalize_optional(&s).as_deref()));
        println!("VID {} {}", i, res_str(&validate_id(&s), validate_id(&s).unwrap_or_default().to_string()));
        println!("VDOM {} {}", i, res_str(&validate_domain(&s), validate_domain(&s).unwrap_or_default()));
    }

    let urls = [
        "file://", "file:///", "file://localhost/", "/", "//", "/a", "a/b", "file://host/a",
        "file://localhostx/a", "file://localhost", "|", "/|x", "/tmp/a.png", "file:///tmp/a.png",
    ];
    for (i, u) in urls.iter().enumerate() {
        println!("URL {} {}", i, py(is_valid_thumbnail_url(&nul(u))));
    }

    let pngs = [png(1), png(2), png(3), Vec::new()];
    for (i, p) in pngs.iter().enumerate() {
        println!("PNG {} {}", i, py(is_valid_png_header(p)));
    }

    let no_kw: [&str; 0] = [];
    let kw_dup = ["a", "a", " ", "b", "|"];
    let items = vec![
        item_case("doc:1", "T", "", "", &no_kw, "", "", 0, None),
        item_case("", "x", "", "", &no_kw, "", "", 0, None),
        item_case("a", "  ", "", "", &no_kw, "", "", 0, None),
        item_case("a", "b", "", "", &no_kw, "public text", "", 0, None),
        item_case("a", "b", "com.example", "Q4 | road", &kw_dup, "public.image", "file:///tmp/a.png", 1, Some(1800000000)),
        item_case("a", "b", "", "", &no_kw, "", "file://localhost/x", 0, Some(-5)),
        item_case("a", "b", "", "", &no_kw, "", "relative/path", 0, None),
        item_case("a", "b", "", "", &no_kw, "", "/abs", 0, None),
        item_case("a", "b", "", "", &no_kw, "", "/", 0, None),
        item_case("a", "b", "", "", &no_kw, "", "", 2, None),
        item_case("a", "b", "", "", &no_kw, "", "", 3, None),
        item_case("a", "b", "", "", &no_kw, "", "", 4, Some(0)),
        item_case("a", "b", "|", "|", &no_kw, "|", "|", 0, None),
        item_case("a", "b", "", "", &no_kw, "", "", 1, None),
    ];
    for (i, it) in items.iter().enumerate() {
        print_item(i, it);
        println!("IVAL {} {}", i, res_unit(&it.validate()));
    }

    let after = [true, true, true, false, false, false];
    let secs: [u64; 6] = [0, 1800000000, 9223372036854775807, 5, 0, 9223372036854775807];
    for i in 0..6 {
        let at = if after[i] {
            UNIX_EPOCH + Duration::from_secs(secs[i])
        } else {
            UNIX_EPOCH - Duration::from_secs(secs[i])
        };
        println!("TIME {} {}", i, system_time_to_unix_secs(at));
    }

    println!("INDEX {}", res_unit(&spotlight_index(&items[..1])));
    println!("INDEX2 {}", res_unit(&spotlight_index(&items[1..2])));
    println!("DEL {}", res_unit(&spotlight_delete(["a", " "])));
    println!("DEL2 {}", res_unit(&spotlight_delete(["a"])));
    println!("DDOM {}", res_unit(&spotlight_delete_domain(&nul("|"))));
    println!("DDOM2 {}", res_unit(&spotlight_delete_domain("d")));
    println!("DALL {}", res_unit(&spotlight_delete_all()));
    println!("AVAIL {}", py(spotlight_available()));
    println!("REPL {}", res_unit(&replace_domain_with_headless("d", &items, true, |_| {})));
    println!("REPL2 {}", res_unit(&replace_domain_with_headless("", &items, true, |_| {})));
    println!("REPL3 {}", res_unit(&replace_domain_with_headless("d", &items[2..3], true, |_| {})));
    println!("REPL4 {}", res_unit(&replace_domain_with_headless("d", &items[0..1], false, |_| {})));
}
