"""Golden driver for part 72.9: the native disk store (persistent/disk.mojo) through PersistentCache.

Run by run.sh with one argument: a fresh scratch directory. The trace prints only values that do
not depend on the wall clock, so the Rust driver (rust_driver/src/main.rs) prints the same lines.
"""

from std.sys import argv

from rune_image.persistent.codec import CachedMeta, CachedEntry, PersistentCacheConfig, PersistentCacheStats
from rune_image.persistent.disk import write_atomic_bytes
from rune_image.persistent.mod import PersistentCache, cache_key


def meta_of(i: Int) -> CachedMeta:
    return CachedMeta(
        etag=Optional[String]("e" + String(i)),
        last_modified=None,
        content_type=Optional[String]("image/png"),
        stored_at_secs=UInt64(1700000000 + i),
        last_accessed_secs=UInt64(1700000000 + i),
        expires_at_secs=None,
        must_revalidate=False,
    )


def text_bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def filled(n: Int, v: UInt8) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(n):
        out.append(v)
    return out^


def opt(s: Optional[String]) -> String:
    if s:
        return s.value()
    return "-"


def show_stats(s: PersistentCacheStats):
    print("stats", s.entries, s.bytes, s.hits, s.misses, s.evictions, s.corruptions)


def show_get(label: String, r: Optional[CachedEntry]):
    if not r:
        print("get", label, "miss")
        return
    var e = r.value().copy()
    print(
        "get", label, "hit", len(e.bytes), Int(e.bytes[0]),
        opt(e.meta.etag), opt(e.meta.last_modified), opt(e.meta.content_type),
    )


def key_hex(k: List[UInt8]) -> String:
    var hex = String("0123456789abcdef")
    var out = String("")
    for b in k:
        var v = Int(b)
        out += String(hex[byte=v >> 4]) + String(hex[byte=v & 15])
    return out


def entry_file(root: String, k: List[UInt8]) -> String:
    var h = key_hex(k)
    return root + "/" + String(h[byte=0:2]) + "/" + String(h[byte=2:64]) + ".rnic"


def main() raises:
    var dir = String(argv()[1])
    var cfg = PersistentCacheConfig.new().with_max_bytes(UInt64(1000)).with_max_entries(3).with_max_entry_bytes(UInt64(500))

    var cache = PersistentCache.open_dir(dir + "/c1", cfg.copy())
    print("open ok")
    show_stats(cache.stats())

    var a1 = cache_key("https://example.test/a1")
    var a2 = cache_key("https://example.test/a2")
    var a3 = cache_key("https://example.test/a3")
    var a4 = cache_key("https://example.test/a4")
    var a5 = cache_key("https://example.test/a5")
    var a6 = cache_key("https://example.test/a6")
    var a7 = cache_key("https://example.test/a7")
    print("put a1", cache.put(a1, filled(100, UInt8(1)), meta_of(1)))
    print("put a2", cache.put(a2, filled(200, UInt8(2)), meta_of(2)))
    print("put a3", cache.put(a3, filled(300, UInt8(3)), meta_of(3)))
    show_stats(cache.stats())
    show_get("a1", cache.get(a1))
    print("put a4", cache.put(a4, filled(100, UInt8(4)), meta_of(4)))
    show_get("a2", cache.get(a2))
    print("put a5", cache.put(a5, filled(400, UInt8(5)), meta_of(5)))
    print("put a6", cache.put(a6, filled(500, UInt8(6)), meta_of(6)))
    try:
        _ = cache.put(a7, filled(600, UInt8(7)), meta_of(7))
        print("err none")
    except e:
        print("err", String(e))
    show_stats(cache.stats())
    print("remove a4", cache.remove(a4))
    print("remove a4 again", cache.remove(a4))

    print("touch a5", cache.touch_meta(a5, Optional[String]("e5b"), Optional[String]("Wed"), Optional[String]("max-age=60")))
    show_get("a5", cache.get(a5))
    print("touch a3", cache.touch_meta(a3, Optional[String]("x"), None, None))
    print("touch a6 no-store", cache.touch_meta(a6, None, None, Optional[String]("no-store")))
    show_get("a6", cache.get(a6))

    # Corrupt the a5 file in place: the next get removes it and counts a corruption.
    write_atomic_bytes(entry_file(dir + "/c1", a5), text_bytes("junk"), False)
    show_get("a5 corrupt", cache.get(a5))
    show_stats(cache.stats())

    print("put z1", cache.put(cache_key("z1"), filled(50, UInt8(9)), meta_of(9)))
    print("put z2", cache.put(cache_key("z2"), filled(60, UInt8(10)), meta_of(10)))
    show_stats(cache.stats())

    # Reopen: the rescan rebuilds the index from the headers on disk.
    var reopened = PersistentCache.open_dir(dir + "/c1", cfg.copy())
    show_stats(reopened.stats())
    show_get("z1", reopened.get(cache_key("z1")))
    show_get("z2", reopened.get(cache_key("z2")))

    # A malformed name in a valid bucket is removed by the next rescan and counted.
    write_atomic_bytes(dir + "/c1/ab/notakey.rnic", text_bytes("x"), False)
    var third = PersistentCache.open_dir(dir + "/c1", cfg.copy())
    show_stats(third.stats())
    third.clear()
    show_stats(third.stats())
    show_get("z1 after clear", third.get(cache_key("z1")))

    # Byte budget: 250 bytes allowed, so a third 100-byte entry evicts the oldest.
    var cfg2 = PersistentCacheConfig.new().with_max_bytes(UInt64(250)).with_max_entries(10).with_max_entry_bytes(UInt64(500))
    var c2 = PersistentCache.open_dir(dir + "/c2", cfg2.copy())
    print("put b1", c2.put(cache_key("b1"), filled(100, UInt8(1)), meta_of(1)))
    print("put b2", c2.put(cache_key("b2"), filled(100, UInt8(2)), meta_of(2)))
    print("put b3", c2.put(cache_key("b3"), filled(100, UInt8(3)), meta_of(3)))
    show_get("b1", c2.get(cache_key("b1")))
    show_get("b2", c2.get(cache_key("b2")))
    show_get("b3", c2.get(cache_key("b3")))
    show_stats(c2.stats())
