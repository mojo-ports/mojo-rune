//! Golden driver for part 72.9 (Rust reference). Runs the upstream `PersistentCache` disk store
//! (src/persistent/, copied verbatim from upstream rune-image) on the same trace as
//! golden_persistent_disk.mojo, and prints the same lines.

mod persistent;

use persistent::{CacheKey, CachedEntry, CachedMeta, PersistentCache, PersistentCacheConfig, PersistentCacheStats, cache_key};
use std::path::PathBuf;
use std::sync::Arc;

fn tf(b: bool) -> &'static str {
    if b { "True" } else { "False" }
}

fn text_bytes(s: &str) -> Vec<u8> {
    s.as_bytes().to_vec()
}

fn filled(n: usize, v: u8) -> Vec<u8> {
    vec![v; n]
}

fn meta_of(i: u64) -> CachedMeta {
    CachedMeta {
        etag: Some(Arc::from(format!("e{}", i).as_str())),
        last_modified: None,
        content_type: Some(Arc::from("image/png")),
        stored_at_secs: 1_700_000_000 + i,
        last_accessed_secs: 1_700_000_000 + i,
        expires_at_secs: None,
        must_revalidate: false,
    }
}

fn opt(s: &Option<Arc<str>>) -> String {
    match s {
        Some(v) => v.to_string(),
        None => "-".to_string(),
    }
}

fn show_stats(s: PersistentCacheStats) {
    println!("stats {} {} {} {} {} {}", s.entries, s.bytes, s.hits, s.misses, s.evictions, s.corruptions);
}

fn show_get(label: &str, r: Option<CachedEntry>) {
    match r {
        None => println!("get {} miss", label),
        Some(e) => println!(
            "get {} hit {} {} {} {} {}",
            label,
            e.bytes.len(),
            e.bytes[0],
            opt(&e.meta.etag),
            opt(&e.meta.last_modified),
            opt(&e.meta.content_type)
        ),
    }
}

fn key_hex(k: &CacheKey) -> String {
    k.iter().map(|b| format!("{:02x}", b)).collect()
}

fn entry_file(root: &str, k: &CacheKey) -> PathBuf {
    let h = key_hex(k);
    PathBuf::from(root).join(&h[..2]).join(format!("{}.rnic", &h[2..]))
}

fn main() {
    let dir = std::env::args().nth(1).expect("scratch directory argument");
    let base = PathBuf::from(&dir);
    let cfg = PersistentCacheConfig::new().with_max_bytes(1000).with_max_entries(3).with_max_entry_bytes(500);

    let cache = PersistentCache::open_dir(base.join("c1"), cfg).expect("open c1");
    println!("open ok");
    show_stats(cache.stats());

    let a1 = cache_key("https://example.test/a1");
    let a2 = cache_key("https://example.test/a2");
    let a3 = cache_key("https://example.test/a3");
    let a4 = cache_key("https://example.test/a4");
    let a5 = cache_key("https://example.test/a5");
    let a6 = cache_key("https://example.test/a6");
    let a7 = cache_key("https://example.test/a7");
    println!("put a1 {}", tf(cache.put(a1, &filled(100, 1), meta_of(1)).unwrap()));
    println!("put a2 {}", tf(cache.put(a2, &filled(200, 2), meta_of(2)).unwrap()));
    println!("put a3 {}", tf(cache.put(a3, &filled(300, 3), meta_of(3)).unwrap()));
    show_stats(cache.stats());
    show_get("a1", cache.get(a1));
    println!("put a4 {}", tf(cache.put(a4, &filled(100, 4), meta_of(4)).unwrap()));
    show_get("a2", cache.get(a2));
    println!("put a5 {}", tf(cache.put(a5, &filled(400, 5), meta_of(5)).unwrap()));
    println!("put a6 {}", tf(cache.put(a6, &filled(500, 6), meta_of(6)).unwrap()));
    match cache.put(a7, &filled(600, 7), meta_of(7)) {
        Ok(_) => println!("err none"),
        Err(e) => println!("err {}", e),
    }
    show_stats(cache.stats());
    println!("remove a4 {}", tf(cache.remove(a4)));
    println!("remove a4 again {}", tf(cache.remove(a4)));

    println!(
        "touch a5 {}",
        tf(cache.touch_meta(a5, Some("e5b"), Some("Wed"), Some("max-age=60")).unwrap())
    );
    show_get("a5", cache.get(a5));
    println!("touch a3 {}", tf(cache.touch_meta(a3, Some("x"), None, None).unwrap()));
    println!("touch a6 no-store {}", tf(cache.touch_meta(a6, None, None, Some("no-store")).unwrap()));
    show_get("a6", cache.get(a6));

    std::fs::create_dir_all(entry_file(&base.join("c1").to_string_lossy(), &a5).parent().unwrap()).unwrap();
    std::fs::write(entry_file(&base.join("c1").to_string_lossy(), &a5), text_bytes("junk")).unwrap();
    show_get("a5 corrupt", cache.get(a5));
    show_stats(cache.stats());

    println!("put z1 {}", tf(cache.put(cache_key("z1"), &filled(50, 9), meta_of(9)).unwrap()));
    println!("put z2 {}", tf(cache.put(cache_key("z2"), &filled(60, 10), meta_of(10)).unwrap()));
    show_stats(cache.stats());

    let reopened = PersistentCache::open_dir(base.join("c1"), cfg).expect("reopen c1");
    show_stats(reopened.stats());
    show_get("z1", reopened.get(cache_key("z1")));
    show_get("z2", reopened.get(cache_key("z2")));

    std::fs::create_dir_all(base.join("c1").join("ab")).unwrap();
    std::fs::write(base.join("c1").join("ab").join("notakey.rnic"), text_bytes("x")).unwrap();
    let third = PersistentCache::open_dir(base.join("c1"), cfg).expect("third c1");
    show_stats(third.stats());
    third.clear().unwrap();
    show_stats(third.stats());
    show_get("z1 after clear", third.get(cache_key("z1")));

    let cfg2 = PersistentCacheConfig::new().with_max_bytes(250).with_max_entries(10).with_max_entry_bytes(500);
    let c2 = PersistentCache::open_dir(base.join("c2"), cfg2).expect("open c2");
    println!("put b1 {}", tf(c2.put(cache_key("b1"), &filled(100, 1), meta_of(1)).unwrap()));
    println!("put b2 {}", tf(c2.put(cache_key("b2"), &filled(100, 2), meta_of(2)).unwrap()));
    println!("put b3 {}", tf(c2.put(cache_key("b3"), &filled(100, 3), meta_of(3)).unwrap()));
    show_get("b1", c2.get(cache_key("b1")));
    show_get("b2", c2.get(cache_key("b2")));
    show_get("b3", c2.get(cache_key("b3")));
    show_stats(c2.stats());
}
