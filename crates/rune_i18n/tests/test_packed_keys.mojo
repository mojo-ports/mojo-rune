# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/packed_keys.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream inline tests of packed_keys.rs (all 6), ported as-is.

Port notes: `Box::leak` and `&'static` slices are owned lists. `packed.materialize()` is compared with the
key list; the `for_each_key` callback is `decode_keys()`. `Catalog::new_packed` is `Catalog.new_packed`
and the `I18n` reads take the explicit `TrackedState`. `assert_eq!(first.as_ptr(), second.as_ptr())`
(the unpacked key list is cached) has no counterpart: the list is built when the catalog is. The codegen
test writes its fixture under `$TMPDIR` (or `/tmp`).
"""

from std.os import getenv, makedirs, remove, rmdir
from std.pathlib import Path
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_core.tracked.mod import TrackedState
from rune_i18n.catalog.mod import Catalog, Key, LocaleInfo
from rune_i18n.catalog.spans import Messages
from rune_i18n.codegen.mod import generate
from rune_i18n.i18n import I18n
from rune_i18n.packed_keys import BLOCK_SIZE, PackedKeys, decode_varint, encode, encode_varint, find_sorted


def _bytes(s: String) -> List[UInt8]:
    return List[UInt8](s.as_bytes())


def _raw(*vals: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        out.append(UInt8(v))
    return out^


def _span(start: Int, length: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for shift in range(0, 32, 8):
        out.append(UInt8((start >> shift) & 0xFF))
    for shift in range(0, 32, 8):
        out.append(UInt8((length >> shift) & 0xFF))
    return out^


def _pack_static(keys: List[String]) raises -> PackedKeys:
    var r = encode(keys)
    assert_true(Bool(r))
    var pair = r.value().copy()
    return PackedKeys(pair[0].copy(), pair[1].copy(), len(keys))


def _opt_eq(a: Optional[Int], b: Optional[Int]) raises:
    assert_equal(Bool(a), Bool(b))
    if a:
        assert_equal(a.value(), b.value())


def _pad4(i: Int) -> String:
    var s = String(i)
    while s.byte_length() < 4:
        s = String("0") + s.copy()
    return s


def _without_last_char(key: String) -> Optional[String]:
    var last = -1
    var n = 0
    for c in key.codepoints():
        last = n
        n += c.utf8_byte_length()
    if last < 0:
        return None
    return String(key[byte=0:last])


def _verify_all(keys: List[String]) raises:
    var packed = _pack_static(keys)
    assert_equal(packed.len(), len(keys))
    assert_equal(packed.is_empty(), len(keys) == 0)

    var decoded = packed.decode_keys()
    assert_equal(len(decoded), len(keys))
    for idx in range(len(keys)):
        assert_equal(decoded[idx], keys[idx])
        var found = packed.find(keys[idx])
        assert_true(Bool(found))
        assert_equal(found.value(), idx)
    var mat = packed.materialize()
    assert_equal(len(mat), len(keys))
    for i in range(len(keys)):
        assert_equal(mat[i], keys[i])

    _opt_eq(packed.find(""), find_sorted(keys, ""))
    _opt_eq(packed.find("\x00"), find_sorted(keys, "\x00"))
    var top = String(chr(0x10FFFF))
    _opt_eq(packed.find(top), find_sorted(keys, top))
    for key in keys:
        var probe = key + "\x00"
        _opt_eq(packed.find(probe), find_sorted(keys, probe))
        probe = key + "~"
        _opt_eq(packed.find(probe), find_sorted(keys, probe))
        var shorter = _without_last_char(key)
        if shorter:
            _opt_eq(packed.find(shorter.value()), find_sorted(keys, shorter.value()))


def test_block_boundaries_round_trip() raises:
    var counts = List[Int]()
    for c in [0, 1, 2, 15, 16, 17, 31, 32, 33, 48, 49, 64, 65]:
        counts.append(c)
    for count in counts:
        var owned = List[String]()
        for i in range(count):
            owned.append(String("section.group.key_") + _pad4(i))
        _verify_all(owned)
        var r = encode(owned).value().copy()
        assert_equal(len(r[0]), (count + BLOCK_SIZE - 1) // BLOCK_SIZE)


def test_prefixes_long_keys_and_utf8() raises:
    var owned = List[String]()
    owned.append("")
    owned.append("a")
    owned.append("ab")
    owned.append("abc")
    owned.append("abd")
    owned.append("b")
    owned.append("caf\u00e8")
    owned.append("caf\u00e9")
    owned.append("caf\u00ea")
    owned.append("prefix.0")
    owned.append("prefix.1")
    owned.append("prefix.10")
    owned.append("prefix.2")
    owned.append('quote"slash\\space ')
    owned.append("\u65e5\u672c\u8a9ea")
    owned.append("\u65e5\u672c\u8a9eb")
    owned.append(String(chr(0x1F600)))
    owned.append(String(chr(0x1F601)))
    owned.append(String(chr(0x1F602)))
    owned.append(String("p") * 100 + ".alpha")
    owned.append(String("p") * 100 + ".beta")
    owned.append(String("p") * 300 + ".alpha")
    owned.append(String("p") * 300 + ".beta")
    owned.append(String("q") * 128 + "." + String("r") * 260)
    sort(owned)
    var dedup = List[String]()
    for k in owned:
        if len(dedup) == 0 or dedup[len(dedup) - 1] != k:
            dedup.append(k)
    _verify_all(dedup)


def test_lcp_differential_against_binary_search() raises:
    var seed = UInt64(0x9E3779B97F4A7C15)
    var owned = List[String]()
    owned.append("")
    for _ in range(511):
        seed = seed * UInt64(6364136223846793005) + UInt64(1442695040888963407)
        var ns = Int(seed >> 32) % 6
        seed = seed * UInt64(6364136223846793005) + UInt64(1442695040888963407)
        var length = Int(seed >> 32) % 28
        var key = String("ns") + String(ns) + "."
        for _ in range(length):
            seed = seed * UInt64(6364136223846793005) + UInt64(1442695040888963407)
            var n = Int(seed >> 32) % 8
            if n == 0:
                key += "."
            elif n == 1:
                key += "_"
            else:
                key += chr(97 + n - 2)
        owned.append(key)
    sort(owned)
    var dedup = List[String]()
    for k in owned:
        if len(dedup) == 0 or dedup[len(dedup) - 1] != k:
            dedup.append(k)
    _verify_all(dedup)


def test_varint_round_trip_and_malformed_streams() raises:
    var values = List[Int]()
    for v in [0, 1, 127, 128, 129, 254, 255, 256, 16383, 16384, 4294967294, 4294967295]:
        values.append(v)
    for value in values:
        var buf = List[UInt8]()
        encode_varint(buf, value)
        var pos = 0
        var got = decode_varint(buf, pos)
        assert_true(Bool(got))
        assert_equal(got.value(), value)
        assert_equal(pos, len(buf))
    var bad = List[List[UInt8]]()
    bad.append(_raw())
    bad.append(_raw(0x80))
    bad.append(_raw(0xFF, 0xFF, 0xFF, 0xFF))
    bad.append(_raw(0xFF, 0xFF, 0xFF, 0xFF, 0x10))
    bad.append(_raw(0x80, 0x80, 0x80, 0x80, 0x80, 0x00))
    for b in bad:
        var pos = 0
        assert_false(Bool(decode_varint(b, pos)))

    var empty_cp = PackedKeys(List[Int](), List[UInt8](), 4294967295)
    assert_false(Bool(empty_cp.find("a")))
    assert_equal(len(empty_cp.materialize()), 0)
    assert_equal(len(empty_cp.decode_keys()), 0)

    var cps = List[Int]()
    cps.append(0)
    var bad_streams = List[PackedKeys]()
    bad_streams.append(PackedKeys(cps.copy(), _raw(0x01, 0x01, 0x61), 1))
    bad_streams.append(PackedKeys(cps.copy(), _raw(0x00, 0x01, 0x61, 0x02, 0x01, 0x62), 2))
    bad_streams.append(PackedKeys(cps.copy(), _raw(0x00, 0x05, 0x61, 0x62, 0x63), 1))
    var cp99 = List[Int]()
    cp99.append(99)
    bad_streams.append(PackedKeys(cp99^, _raw(0x00, 0x01, 0x61), 1))
    for p in bad_streams:
        assert_false(Bool(p.find("b")))

    var invalid_utf8 = PackedKeys(cps.copy(), _raw(0x00, 0x02, 0xFF, 0xFE), 1)
    assert_equal(len(invalid_utf8.decode_keys()), 0)
    assert_equal(len(invalid_utf8.materialize()), 0)

    var non_max = PackedKeys(
        cps.copy(),
        _raw(0x00, 0x03, 0x61, 0x62, 0x63, 0x00, 0x03, 0x61, 0x62, 0x64, 0x00, 0x04, 0x61, 0x62, 0x64, 0x65),
        3,
    )
    assert_equal(non_max.find("abc").value(), 0)
    assert_equal(non_max.find("abd").value(), 1)
    assert_equal(non_max.find("abde").value(), 2)
    assert_false(Bool(non_max.find("abe")))


def _locales() -> List[LocaleInfo]:
    var l = List[LocaleInfo]()
    l.append(LocaleInfo.new("en", "en", "English", False))
    l.append(LocaleInfo.new("fr", "fr", "Fran\u00e7ais", False))
    l.append(LocaleInfo.new("de", "de", "Deutsch", False))
    return l^


def _en_spans() -> List[UInt8]:
    var s = _span(0, 5)
    s.extend(_span(5, 4))
    s.extend(_span(9, 6))
    return s^


def _fr_spans() -> List[UInt8]:
    var s = _span(0, 6)
    s.extend(_span(6, 6))
    s.extend(_span(12, 4))
    return s^


def _messages() -> List[Messages]:
    var m = List[Messages]()
    m.append(Messages.new("CloseOpenCoffee", _en_spans()))
    m.append(Messages.later())
    m.append(Messages.later())
    return m^


def test_catalog_new_packed_matches_slice_and_lazily_unpacks() raises:
    var st = TrackedState()
    var empty = Catalog.new_packed(
        PackedKeys(List[Int](), List[UInt8](), 0), List[String](), List[List[Int]](), List[LocaleInfo](), List[Messages]()
    )
    assert_equal(empty.key_count(), 0)
    assert_false(Bool(empty.find_key("")))
    assert_equal(len(empty.keys()), 0)

    var keys = List[String]()
    keys.append("app.close")
    keys.append("app.open")
    keys.append("caf\u00e9")
    var cps = List[Int]()
    cps.append(0)
    var packed_keys = PackedKeys(
        cps.copy(),
        _raw(
            0x00, 0x09, 0x61, 0x70, 0x70, 0x2E, 0x63, 0x6C, 0x6F, 0x73, 0x65,
            0x04, 0x04, 0x6F, 0x70, 0x65, 0x6E,
            0x00, 0x05, 0x63, 0x61, 0x66, 0xC3, 0xA9,
        ),
        3,
    )
    var slice_cat = Catalog.new(keys.copy(), List[String](), List[List[Int]](), _locales(), _messages())
    var i18n = I18n(Catalog.new_packed(packed_keys^, List[String](), List[List[Int]](), _locales(), _messages()))

    assert_equal(slice_cat.key_count(), 3)
    assert_equal(i18n.catalog.key_count(), 3)
    for key in keys:
        var expected = Key.named(keys, key)
        assert_true(slice_cat.find_key(key).value() == expected)
        assert_true(i18n.catalog.find_key(key).value() == expected)
    assert_false(Bool(slice_cat.find_key("app.missing")))
    assert_false(Bool(i18n.catalog.find_key("app.missing")))

    var rejected = False
    try:
        i18n.catalog.load_blob(1, "FermerOuvrirCafe", List[UInt8](length=16, fill=0), st)
    except:
        rejected = True
    assert_true(rejected)
    i18n.catalog.load_blob(1, "FermerOuvrirCafe", _fr_spans(), st)
    i18n.catalog.load_json(2, '{"app.open":"Oeffnen","caf\u00e9":"Kaffee","extra":"x"}', st)
    assert_equal(i18n.text_in(0, Key.named(keys, "app.close")), "Close")
    assert_equal(i18n.text_in(1, Key.named(keys, "app.open")), "Ouvrir")
    assert_equal(i18n.text_in(2, Key.named(keys, "app.open")), "Oeffnen")
    assert_equal(i18n.text_in(2, Key.named(keys, "caf\u00e9")), "Kaffee")
    assert_equal(i18n.text_in(2, Key.named(keys, "app.close")), "Close")

    var first = i18n.catalog.keys()
    var expected_keys = slice_cat.keys()
    assert_equal(len(first), len(expected_keys))
    for i in range(len(first)):
        assert_equal(first[i], expected_keys[i])


def _write_text(path: String, text: String) raises:
    with open(path, "w") as f:
        f.write_bytes(_bytes(text))


def _read_text(path: String) raises -> String:
    with open(path, "r") as f:
        return String(unsafe_from_utf8=f.read_bytes())


def test_codegen_emits_packed_keys_and_keeps_const_keys() raises:
    var tmp = getenv("TMPDIR")
    if tmp.byte_length() == 0:
        tmp = "/tmp"
    var root = tmp + "/rune-i18n-packed-cg-test"
    var layer = root + "/src/app"
    var out = root + "/out"
    makedirs(layer, exist_ok=True)
    makedirs(out, exist_ok=True)
    _write_text(
        root + "/src/locales.json",
        '{"layers":["app"],"locales":[{"id":"en","tag":"en","label":"English"}]}',
    )
    _write_text(layer + "/en.json", '{"a.one":"1","a.other":"n","b":"x"}')
    generate(root + "/src", out)
    var generated = _read_text(out + "/i18n.rs")
    assert_true("pub const KEYS: &[&str] = &[" in generated)
    assert_true("static PACKED_KEYS: ::rune_i18n::PackedKeys = ::rune_i18n::PackedKeys::new(" in generated)
    assert_true(
        "::rune_i18n::Catalog::new_packed(PACKED_KEYS, &[], &PLURAL_FORMS, &LOCALES, &[]).with_packed_plurals(PLURAL_POOL, &PLURAL_OFFS).with_embedded_messages("
        in generated
    )
    assert_true('const PLURAL_POOL: &str = concat!(\n    "a",\n);' in generated)
    assert_true("static PLURAL_OFFS: [u32; 2] = [\n        0, 1,\n    ];" in generated)
    _write_text(layer + "/en.json", "{}")
    generate(root + "/src", out)
    var empty = _read_text(out + "/i18n.rs")
    assert_true('&[],\n    b"",\n    0,' in empty)
    for name in ["i18n/en.txt", "i18n/en.spans", "i18n/manifest.json", "i18n-all.txt", "i18n-all.spans", "i18n.rs"]:
        remove(out + "/" + name)
    rmdir(out + "/i18n")
    rmdir(out)
    remove(layer + "/en.json")
    rmdir(layer)
    remove(root + "/src/locales.json")
    rmdir(root + "/src")
    rmdir(root)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
